import AppKit
import MarkodeCore
import Observation
import SwiftUI

nonisolated enum OverlayTool: Hashable, Sendable {
    case select
    case arrow
    case rect
    case highlight
    case cover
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
    case cover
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
    var redactionRects: [CGRect] = []
    var isDrawingAnnotation: Bool = false
    var isAdjustingDraft: Bool = false
    var cancelActiveStrokeToken: Int = 0
    var isNoteFocused: Bool = false
    var focusNoteRequestToken: Int = 0
    var blurNoteRequestToken: Int = 0

    var canUseCover: Bool {
        committed.isEmpty
    }

    var canUndoDraft: Bool {
        !draftUndoStack.isEmpty || (draftRect != nil) || (canUseCover && !redactionRects.isEmpty)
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
    private var screenParametersObserver: NSObjectProtocol?
    private var previousApp: NSRunningApplication?
    private var previousPresentationOptions: NSApplication.PresentationOptions?
    private var finishAfterSave: Bool = false

    var hasUnsavedDraft: Bool {
        guard let state else { return false }
        if state.isSaving {
            return true
        }
        guard state.draftRect != nil else { return false }
        let hasNote = !state.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasNote || !state.draftAnnotations.isEmpty
    }

    func showUnsavedDraftWarning() {
        guard let state else { return }
        state.error = String(localized: "Save or cancel this mark before quitting")
    }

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
            onApplyCover: { [weak self] rect in self?.applyCover(rectInPoints: rect) },
            onUndoAnnotation: { [weak self] in self?.undoButtonAction() }
        )
        overlayWindow.contentView = NSHostingView(rootView: rootView)
        self.window = overlayWindow

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenParametersChange()
            }
        }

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
        if tool == .cover, !state.canUseCover {
            return
        }
        if state.isDrawingAnnotation || state.isAdjustingDraft {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
            state.isAdjustingDraft = false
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

    func applyCover(rectInPoints: CGRect) {
        guard let state, state.canUseCover, !state.isSaving else { return }
        let standardized = rectInPoints.standardized
        let pixelRect = Self.outwardPixelRect(for: standardized, scale: state.frame.session.scale)
        guard !pixelRect.isEmpty else { return }
        state.redactionRects.append(standardized)
        state.draftUndoStack.append(.cover)
    }

    func appendDraftAnnotation(_ annotation: DraftAnnotation) {
        guard let state, !state.isSaving else { return }
        state.draftAnnotations.append(annotation)
        state.draftUndoStack.append(.annotation)
    }

    func undoLastAnnotationOrDraft() {
        guard let state, !state.isSaving else { return }
        if state.isDrawingAnnotation || state.isAdjustingDraft {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
            state.isAdjustingDraft = false
            return
        }
        if popDraftUndoEntry(in: state) {
            return
        }
        if state.draftRect != nil {
            cancelDraft()
        } else if state.canUseCover, !state.redactionRects.isEmpty {
            state.redactionRects.removeLast()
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
        case .cover:
            if !state.redactionRects.isEmpty {
                state.redactionRects.removeLast()
            }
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
            if state.isDrawingAnnotation || state.isAdjustingDraft {
                state.cancelActiveStrokeToken += 1
                state.isDrawingAnnotation = false
                state.isAdjustingDraft = false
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

        // Command+Z: let focused NSTextView undo text; otherwise undo annotation/cover/draft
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
                    selectTool(.cover)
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
                    selectTool(.cover)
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
        if state.draftRect != nil, !state.isDrawingAnnotation, !state.isAdjustingDraft, state.noteCardFrame.contains(point) {
            return false
        }

        if state.isSaving {
            return true
        }
        if state.isDrawingAnnotation || state.isAdjustingDraft {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
            state.isAdjustingDraft = false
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
        if state.isDrawingAnnotation || state.isAdjustingDraft {
            state.cancelActiveStrokeToken += 1
        }
        state.isDrawingAnnotation = false
        state.isAdjustingDraft = false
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

        if state.isDrawingAnnotation || state.isAdjustingDraft {
            state.cancelActiveStrokeToken += 1
            state.isDrawingAnnotation = false
            state.isAdjustingDraft = false
        }
        state.activeTool = .select

        finishAfterSave = false
        state.isSaving = true
        state.error = nil

        let currentFrame = state.frame
        let scale = currentFrame.session.scale
        let pixelRect = Self.outwardPixelRect(for: rectInPoints, scale: scale)
        let annotationsSnapshot = state.draftAnnotations
        let pixelAnnotations = annotationsSnapshot.map { $0.pixelAnnotation(scale: scale) }
        let redactionRectsSnapshot = state.redactionRects
        let pixelRedactions = redactionRectsSnapshot
            .map { Self.outwardPixelRect(for: $0, scale: scale) }
            .filter { !$0.isEmpty }

        Task { [weak self] in
            do {
                let frameToCommit: FrozenFrame
                if !pixelRedactions.isEmpty {
                    let baseImage = currentFrame.image
                    let redactedImage: SendableImage? = await Task.detached(priority: .userInitiated) {
                        guard let cgImage = ImageRendering.redacted(
                            baseImage.cgImage,
                            rects: pixelRedactions
                        ) else {
                            return nil
                        }
                        return SendableImage(cgImage: cgImage)
                    }.value

                    guard let redactedImage else {
                        guard let self, self.state === state else { return }
                        self.finishAfterSave = false
                        state.error = String(localized: "Couldn't apply cover areas to the screenshot.")
                        state.isSaving = false
                        return
                    }
                    frameToCommit = currentFrame.replacingImage(redactedImage)
                } else {
                    frameToCommit = currentFrame
                }

                let fragment = try await model.commitFragment(
                    in: frameToCommit,
                    rect: pixelRect,
                    note: trimmedNote,
                    annotations: pixelAnnotations
                )
                guard let self, self.state === state else { return }
                if !pixelRedactions.isEmpty {
                    state.frame = frameToCommit
                    state.redactionRects.removeAll()
                }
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
                state.activeTool = .select
                state.isDrawingAnnotation = false
                state.isAdjustingDraft = false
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

    private func handleScreenParametersChange() {
        guard let state else { return }
        let targetDisplayID = state.frame.displayID
        let expectedSize = state.frame.screenFrame.size

        let matchingScreen = NSScreen.screens.first { screen in
            guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDirectDisplayID(screenNumber.uint32Value) == targetDisplayID
        }

        guard let matchingScreen else {
            dismiss()
            return
        }

        let currentSize = matchingScreen.frame.size
        if abs(currentSize.width - expectedSize.width) > 0.5
            || abs(currentSize.height - expectedSize.height) > 0.5
        {
            dismiss()
        }
    }

    private nonisolated static func outwardPixelRect(
        for rectInPoints: CGRect,
        scale: Double
    ) -> PixelRect {
        let standardized = rectInPoints.standardized
        guard !standardized.isNull,
              !standardized.isInfinite,
              standardized.minX.isFinite,
              standardized.minY.isFinite,
              standardized.maxX.isFinite,
              standardized.maxY.isFinite,
              standardized.width > 0,
              standardized.height > 0,
              scale.isFinite,
              scale > 0 else {
            return PixelRect(x: 0, y: 0, width: 0, height: 0)
        }
        let s = CGFloat(scale)
        let minX = Int(floor(standardized.minX * s))
        let minY = Int(floor(standardized.minY * s))
        let maxX = Int(ceil(standardized.maxX * s))
        let maxY = Int(ceil(standardized.maxY * s))
        return PixelRect(
            x: minX,
            y: minY,
            width: max(0, maxX - minX),
            height: max(0, maxY - minY)
        )
    }

    private func tearDownWindow() {
        finishAfterSave = false
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
            screenParametersObserver = nil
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
