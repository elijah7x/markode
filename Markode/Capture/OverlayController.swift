import AppKit
import MarkodeCore
import Observation
import SwiftUI

nonisolated enum OverlayTool: Hashable, Sendable {
    case select
    case arrow
    case rect
    case highlight
    case mosaic
}

nonisolated enum DraftAnnotation: Equatable, Sendable {
    case arrow(from: CGPoint, to: CGPoint)
    case rect(CGRect)
    case highlight(points: [CGPoint])

    func pixelAnnotation(scale: Double) -> FragmentAnnotation {
        let s = CGFloat(scale)
        switch self {
        case .arrow(let from, let to):
            return .arrow(
                from: PixelPoint(CGPoint(x: from.x * s, y: from.y * s)),
                to: PixelPoint(CGPoint(x: to.x * s, y: to.y * s))
            )
        case .rect(let rect):
            return .rect(
                PixelRect(
                    CGRect(
                        x: rect.minX * s,
                        y: rect.minY * s,
                        width: rect.width * s,
                        height: rect.height * s
                    )
                )
            )
        case .highlight(let points):
            return .highlight(
                points: points.map { point in
                    PixelPoint(CGPoint(x: point.x * s, y: point.y * s))
                }
            )
        }
    }
}

nonisolated enum DraftUndoEntry: Sendable {
    case annotation
    case mosaic(previousImage: SendableImage)
}

nonisolated struct CommittedMark: Identifiable, Equatable, Sendable {
    let id: UUID
    let rectInPoints: CGRect
    let number: Int
    let note: String
    var annotationsInPoints: [DraftAnnotation] = []
}

@Observable
final class OverlayState {
    var frame: FrozenFrame
    var nextNumber: Int
    var committed: [CommittedMark] = []
    var draftRect: CGRect?
    var note: String = ""
    var isSaving: Bool = false
    var error: String?
    var topHUDFrame: CGRect = .zero
    var noteCardFrame: CGRect = .zero

    var activeTool: OverlayTool = .select
    var draftAnnotations: [DraftAnnotation] = []
    var draftUndoStack: [DraftUndoEntry] = []
    var sessionMosaicHistory: [SendableImage] = []
    var isDrawingAnnotation: Bool = false
    var cancelActiveStrokeToken: Int = 0
    var isNoteFocused: Bool = false
    var focusNoteRequestToken: Int = 0
    var blurNoteRequestToken: Int = 0

    var canUseMosaic: Bool {
        committed.isEmpty
    }

    var canUndoDraft: Bool {
        !draftUndoStack.isEmpty || (draftRect != nil)
    }

    var canUndoAnnotation: Bool {
        !draftUndoStack.isEmpty
    }

    init(frame: FrozenFrame, nextNumber: Int = 1) {
        self.frame = frame
        self.nextNumber = nextNumber
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

final class OverlayController {
    private weak var model: AppModel?
    private var window: OverlayWindow?
    private var state: OverlayState?
    private var eventMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var previousPresentationOptions: NSApplication.PresentationOptions?
    private var finishAfterSave: Bool = false

    init(model: AppModel) {
        self.model = model
    }

    func present(_ frame: FrozenFrame) {
        tearDownWindow()

        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontmost
        } else {
            previousApp = nil
        }

        previousPresentationOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideMenuBar, .hideDock]

        let overlayState = OverlayState(
            frame: frame,
            nextNumber: model?.snapshot.nextNumber ?? 1
        )
        self.state = overlayState

        let overlayWindow = OverlayWindow(
            contentRect: frame.screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        overlayWindow.setFrame(frame.screenFrame, display: true)
        // Strictly below .floating (3) so IME voice panels (DoubaoIme, WeType, Dictation) sit above it.
        overlayWindow.level = NSWindow.Level(
            rawValue: Int(CGWindowLevelForKey(.floatingWindow)) - 1
        )
        overlayWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        overlayWindow.isOpaque = true
        overlayWindow.hasShadow = false
        overlayWindow.backgroundColor = .black
        overlayWindow.isReleasedWhenClosed = false

        let rootView = OverlayView(
            state: overlayState,
            onSave: { [weak self] in self?.saveDraft() },
            onCancelDraft: { [weak self] in self?.cancelDraft() },
            onDeleteCommitted: { [weak self] id in self?.deleteCommitted(id) },
            onSelectTool: { [weak self] tool in self?.selectTool(tool) },
            onAppendAnnotation: { [weak self] annotation in self?.appendDraftAnnotation(annotation) },
            onApplyMosaic: { [weak self] rect in self?.applyMosaic(rectInPoints: rect) },
            onUndoAnnotation: { [weak self] in self?.undoButtonAction() }
        )
        overlayWindow.contentView = NSHostingView(rootView: rootView)
        self.window = overlayWindow

        // NSEvent is not Sendable, so only primitive event values cross `assumeIsolated`.
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .rightMouseDown]) { [weak self] event in
            switch event.type {
            case .keyDown:
                let keyCode = event.keyCode
                let modifierRawValue = event.modifierFlags.rawValue
                let windowNumber = event.windowNumber
                let consumed = MainActor.assumeIsolated {
                    self?.handleKeyDown(
                        keyCode: keyCode,
                        modifierRawValue: modifierRawValue,
                        windowNumber: windowNumber
                    ) ?? false
                }
                return consumed ? nil : event
            case .rightMouseDown:
                let locationInWindow = event.locationInWindow
                let windowNumber = event.windowNumber
                let consumed = MainActor.assumeIsolated {
                    self?.handleRightMouseDown(
                        locationInWindow: locationInWindow,
                        windowNumber: windowNumber
                    ) ?? false
                }
                return consumed ? nil : event
            default:
                return event
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        overlayWindow.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        let appToRestore = previousApp
        previousApp = nil
        tearDownWindow()
        model?.markingEnded()
        if let appToRestore, !appToRestore.isTerminated {
            appToRestore.activate()
        }
    }

    func deleteCommitted(_ id: UUID) {
        guard let state, let model else { return }
        state.error = nil
        Task { [weak self] in
            do {
                try await model.deleteThrowing([id])
                guard let self, self.state === state else { return }
                state.committed.removeAll { $0.id == id }
                state.error = nil
            } catch {
                guard let self, self.state === state else { return }
                state.error = error.localizedDescription
            }
        }
    }

    func selectTool(_ tool: OverlayTool) {
        guard let state, !state.isSaving else { return }
        if tool == .mosaic, !state.canUseMosaic {
            return
        }
        if state.isDrawingAnnotation {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
        }
        let nextTool: OverlayTool = (state.activeTool == tool) ? .select : tool
        state.activeTool = nextTool
        if nextTool != .select {
            state.blurNoteRequestToken += 1
            if window?.firstResponder is NSTextView {
                window?.makeFirstResponder(nil)
            }
            state.isNoteFocused = false
        }
    }

    func applyMosaic(rectInPoints: CGRect) {
        guard let state, state.canUseMosaic, !state.isSaving else { return }
        let scale = state.frame.session.scale
        let pixelRect = PixelRect(
            CGRect(
                x: rectInPoints.minX * scale,
                y: rectInPoints.minY * scale,
                width: rectInPoints.width * scale,
                height: rectInPoints.height * scale
            )
        )
        guard !pixelRect.isEmpty else { return }
        let blockSize = max(12, Int((10.0 * scale).rounded()))
        guard let updated = ImageRendering.pixelated(
            state.frame.image.cgImage,
            rects: [pixelRect],
            blockSize: blockSize
        ) else {
            return
        }
        let previousImage = state.frame.image
        state.sessionMosaicHistory.append(previousImage)
        state.draftUndoStack.append(.mosaic(previousImage: previousImage))
        state.frame = state.frame.replacingImage(SendableImage(cgImage: updated))
    }

    func appendDraftAnnotation(_ annotation: DraftAnnotation) {
        guard let state, !state.isSaving else { return }
        state.draftAnnotations.append(annotation)
        state.draftUndoStack.append(.annotation)
    }

    func undoLastAnnotationOrDraft() {
        guard let state, !state.isSaving else { return }
        if state.isDrawingAnnotation {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
            return
        }
        if popDraftUndoEntry(in: state) {
            return
        }
        if state.draftRect != nil {
            cancelDraft()
        } else if state.canUseMosaic, let previousImage = state.sessionMosaicHistory.popLast() {
            state.frame = state.frame.replacingImage(previousImage)
        }
    }

    func undoButtonAction() {
        guard let state, !state.isSaving else { return }
        _ = popDraftUndoEntry(in: state)
    }

    @discardableResult
    private func popDraftUndoEntry(in state: OverlayState) -> Bool {
        guard let entry = state.draftUndoStack.popLast() else {
            return false
        }
        switch entry {
        case .annotation:
            if !state.draftAnnotations.isEmpty {
                state.draftAnnotations.removeLast()
            }
        case .mosaic(let previousImage):
            if let matchIndex = state.sessionMosaicHistory.lastIndex(where: {
                $0.cgImage === previousImage.cgImage
            }) {
                state.sessionMosaicHistory.remove(at: matchIndex)
            } else if !state.sessionMosaicHistory.isEmpty {
                state.sessionMosaicHistory.removeLast()
            }
            state.frame = state.frame.replacingImage(previousImage)
        }
        return true
    }

    /// Handles Esc, tool shortcuts, Undo, and Return/Enter while preserving IME composition.
    private func handleKeyDown(
        keyCode: UInt16,
        modifierRawValue: UInt,
        windowNumber: Int
    ) -> Bool {
        guard let window,
              window.windowNumber == windowNumber,
              let state else {
            return false
        }
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true {
            return false
        }
        let isTextFocused = window.firstResponder is NSTextView
        let shortcutModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let modifiers = NSEvent.ModifierFlags(rawValue: modifierRawValue)
            .intersection(shortcutModifiers)

        // Escape: layered cancel
        if keyCode == 53 {
            if state.isSaving {
                finishAfterSave = false
                return true
            }
            if state.isDrawingAnnotation {
                state.cancelActiveStrokeToken += 1
                state.isDrawingAnnotation = false
                return true
            }
            if state.activeTool != .select {
                state.activeTool = .select
                return true
            }
            if state.draftRect != nil {
                cancelDraft()
            } else {
                dismiss()
            }
            return true
        }

        // Command+Z: let focused NSTextView undo text; otherwise undo annotation/mosaic/draft
        if keyCode == 6, modifiers == [.command] {
            if isTextFocused {
                return false
            }
            undoLastAnnotationOrDraft()
            return true
        }

        // Tool shortcuts when an active draft exists
        if state.draftRect != nil, !state.isSaving {
            if modifiers == [.command] {
                switch keyCode {
                case 18:
                    selectTool(.arrow)
                    return true
                case 19:
                    selectTool(.rect)
                    return true
                case 20:
                    selectTool(.highlight)
                    return true
                case 21:
                    selectTool(.mosaic)
                    return true
                default:
                    break
                }
            } else if modifiers.isEmpty, !isTextFocused {
                switch keyCode {
                case 0:
                    selectTool(.arrow)
                    return true
                case 15:
                    selectTool(.rect)
                    return true
                case 4:
                    selectTool(.highlight)
                    return true
                case 11:
                    selectTool(.mosaic)
                    return true
                default:
                    break
                }
            }
        }

        // Return or Keypad Enter without Command/Option/Control/Shift modifiers
        if (keyCode == 36 || keyCode == 76), modifiers.isEmpty {
            if state.isSaving {
                finishAfterSave = true
                return true
            }
            if state.draftRect != nil {
                saveDraft()
            } else {
                dismiss()
            }
            return true
        }

        return false
    }

    /// Handles right-click with layered cancellation, while letting context menus pass through
    /// for saved chips in the top HUD and the active note card.
    private func handleRightMouseDown(
        locationInWindow: NSPoint,
        windowNumber: Int
    ) -> Bool {
        guard let window,
              window.windowNumber == windowNumber,
              let contentView = window.contentView,
              let state else {
            return false
        }

        let localPoint = contentView.convert(locationInWindow, from: nil)
        let point = contentView.isFlipped
            ? localPoint
            : CGPoint(x: localPoint.x, y: contentView.bounds.height - localPoint.y)

        if state.draftRect == nil, !state.committed.isEmpty, state.topHUDFrame.contains(point) {
            return false
        }
        if state.draftRect != nil, !state.isDrawingAnnotation, state.noteCardFrame.contains(point) {
            return false
        }

        if state.isSaving {
            return true
        }
        if state.isDrawingAnnotation {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
            return true
        }
        if state.activeTool != .select {
            state.activeTool = .select
            return true
        }
        if state.draftRect != nil {
            cancelDraft()
        } else {
            dismiss()
        }
        return true
    }

    private func cancelDraft() {
        guard let state, !state.isSaving else { return }
        if state.isDrawingAnnotation {
            state.cancelActiveStrokeToken += 1
        }
        state.isDrawingAnnotation = false
        state.activeTool = .select
        state.draftRect = nil
        state.note = ""
        state.error = nil
        state.draftAnnotations.removeAll()
        state.draftUndoStack.removeAll()
        state.isNoteFocused = false
        if window?.firstResponder is NSTextView {
            window?.makeFirstResponder(nil)
        }
    }

    private func saveDraft() {
        guard let state,
              let model,
              !state.isSaving,
              let rectInPoints = state.draftRect else {
            return
        }
        let trimmedNote = state.note.trimmingCharacters(in: .whitespacesAndNewlines)

        if state.isDrawingAnnotation {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
        }
        state.activeTool = .select

        finishAfterSave = false
        state.isSaving = true
        state.error = nil

        let currentFrame = state.frame
        let scale = currentFrame.session.scale
        let pixelRect = PixelRect(
            CGRect(
                x: rectInPoints.minX * scale,
                y: rectInPoints.minY * scale,
                width: rectInPoints.width * scale,
                height: rectInPoints.height * scale
            )
        )
        let annotationsSnapshot = state.draftAnnotations
        let pixelAnnotations = annotationsSnapshot.map { $0.pixelAnnotation(scale: scale) }

        Task { [weak self] in
            do {
                let fragment = try await model.commitFragment(
                    in: currentFrame,
                    rect: pixelRect,
                    note: trimmedNote,
                    annotations: pixelAnnotations
                )
                guard let self, self.state === state else { return }
                state.committed.append(
                    CommittedMark(
                        id: fragment.id,
                        rectInPoints: rectInPoints,
                        number: fragment.number,
                        note: trimmedNote,
                        annotationsInPoints: annotationsSnapshot
                    )
                )
                state.nextNumber = max(fragment.number + 1, model.snapshot.nextNumber)
                state.draftRect = nil
                state.note = ""
                state.error = nil
                state.draftAnnotations.removeAll()
                state.draftUndoStack.removeAll()
                state.sessionMosaicHistory.removeAll()
                state.activeTool = .select
                state.isDrawingAnnotation = false
                state.isNoteFocused = false
                if self.window?.firstResponder is NSTextView {
                    self.window?.makeFirstResponder(nil)
                }
                state.isSaving = false
                if self.finishAfterSave {
                    self.finishAfterSave = false
                    self.dismiss()
                }
            } catch {
                guard let self, self.state === state else { return }
                self.finishAfterSave = false
                state.error = error.localizedDescription
                state.isSaving = false
            }
        }
    }

    private func tearDownWindow() {
        finishAfterSave = false
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let previousPresentationOptions {
            NSApp.presentationOptions = previousPresentationOptions
            self.previousPresentationOptions = nil
        }
        window?.orderOut(nil)
        window?.close()
        window = nil
        state = nil
    }
}
