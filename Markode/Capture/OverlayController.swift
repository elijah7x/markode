import AppKit
import MarkodeCore
import Observation
import SwiftUI

nonisolated struct CommittedMark: Identifiable, Equatable, Sendable {
    let id: UUID
    let rectInPoints: CGRect
    let number: Int
}

@Observable
final class OverlayState {
    let frame: FrozenFrame
    var nextNumber: Int
    var committed: [CommittedMark] = []
    var draftRect: CGRect?
    var note: String = ""
    var isSaving: Bool = false
    var error: String?

    init(frame: FrozenFrame, nextNumber: Int = 1) {
        self.frame = frame
        self.nextNumber = nextNumber
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class OverlayController {
    private weak var model: AppModel?
    private var window: OverlayWindow?
    private var state: OverlayState?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?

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
        overlayWindow.level = .screenSaver
        overlayWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        overlayWindow.isOpaque = true
        overlayWindow.hasShadow = false
        overlayWindow.backgroundColor = .black
        overlayWindow.isReleasedWhenClosed = false

        let rootView = OverlayView(
            state: overlayState,
            onSave: { [weak self] in self?.saveDraft() },
            onCancelDraft: { [weak self] in self?.cancelDraft() },
            onFinish: { [weak self] in self?.dismiss() }
        )
        overlayWindow.contentView = NSHostingView(rootView: rootView)
        self.window = overlayWindow

        // NSEvent is not Sendable, so only the Bool decision crosses `assumeIsolated`.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let consumed = MainActor.assumeIsolated { self?.handleEscape() ?? false }
            return consumed ? nil : event
        }

        NSApp.activate()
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

    /// Esc: an IME composition keeps the key; otherwise cancel the draft box, or finish marking.
    /// Returns whether the event was consumed.
    private func handleEscape() -> Bool {
        if let textView = window?.firstResponder as? NSTextView, textView.hasMarkedText() {
            return false
        }
        if state?.isSaving == true {
            return true
        }
        if state?.draftRect != nil {
            cancelDraft()
        } else {
            dismiss()
        }
        return true
    }

    private func cancelDraft() {
        guard let state, !state.isSaving else { return }
        state.draftRect = nil
        state.note = ""
        state.error = nil
    }

    private func saveDraft() {
        guard let state,
              let model,
              !state.isSaving,
              let rectInPoints = state.draftRect else {
            return
        }
        let trimmedNote = state.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNote.isEmpty else { return }

        state.isSaving = true
        state.error = nil

        let scale = state.frame.session.scale
        let pixelRect = PixelRect(
            CGRect(
                x: rectInPoints.minX * scale,
                y: rectInPoints.minY * scale,
                width: rectInPoints.width * scale,
                height: rectInPoints.height * scale
            )
        )

        Task {
            do {
                let fragment = try await model.commitFragment(
                    in: state.frame,
                    rect: pixelRect,
                    note: trimmedNote
                )
                state.committed.append(
                    CommittedMark(
                        id: fragment.id,
                        rectInPoints: rectInPoints,
                        number: fragment.number
                    )
                )
                state.nextNumber = max(fragment.number + 1, model.snapshot.nextNumber)
                state.draftRect = nil
                state.note = ""
                state.error = nil
                state.isSaving = false
            } catch {
                state.error = error.localizedDescription
                state.isSaving = false
            }
        }
    }

    private func tearDownWindow() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        window?.orderOut(nil)
        window?.close()
        window = nil
        state = nil
    }
}
