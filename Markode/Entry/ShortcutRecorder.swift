import AppKit
import Observation
import SwiftUI

@Observable
private final class RecorderSession {
    var isRecording: Bool = false
    var warning: String?
    private var monitor: Any?

    func start(onRecorded: @escaping @MainActor (Shortcut) -> Void) {
        stop()
        warning = nil
        isRecording = true

        // NSEvent is not Sendable, so only the Bool decision crosses `assumeIsolated`.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event, onRecorded: onRecorded) ?? false }
            return consumed ? nil : event
        }
    }

    /// Returns whether the event was consumed.
    private func handle(_ event: NSEvent, onRecorded: @MainActor (Shortcut) -> Void) -> Bool {
        guard isRecording else { return false }
        if event.keyCode == 53 {
            stop()
            return true
        }
        if let shortcut = Shortcut(event: event) {
            onRecorded(shortcut)
            stop()
        } else {
            warning = String(localized: "Use ⌘, ⌥ or ⌃ with a key")
        }
        return true
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    @State private var session = RecorderSession()

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button {
                if session.isRecording {
                    session.stop()
                } else {
                    session.start { newShortcut in
                        shortcut = newShortcut
                    }
                }
            } label: {
                Group {
                    if session.isRecording {
                        Text("Type a shortcut…")
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(shortcut.displayString)
                            .fontDesign(.monospaced)
                    }
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(session.isRecording ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.14))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(session.isRecording ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            if let warning = session.warning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            session.stop()
        }
    }
}
