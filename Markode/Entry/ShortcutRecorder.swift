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
    @Environment(\.isEnabled) private var isEnabled
    @State private var session = RecorderSession()
    @State private var isHovered = false

    private let keycapShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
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
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        } else {
                            Text(shortcut.displayString)
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.inkPrimary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 128, minHeight: 28, maxHeight: 28)
                    .background(keycapShape.fill(keycapFill))
                    .overlay(
                        keycapShape.strokeBorder(
                            session.isRecording ? Theme.accent : Theme.hairlineStrong,
                            lineWidth: 1
                        )
                    )
                    .contentShape(keycapShape)
                }
                .buttonStyle(.plain)
                .onHover { isHovered = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.12), value: session.isRecording)

                if shortcut != .defaultMark && !session.isRecording {
                    MarkodeIconButton(
                        systemName: "arrow.counterclockwise",
                        size: 26,
                        help: String(localized: "Reset shortcut")
                    ) {
                        session.warning = nil
                        shortcut = .defaultMark
                    }
                }
            }

            if let warning = session.warning {
                Text(warning)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.statusWarning)
            }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                isHovered = false
                session.stop()
            }
        }
        .onDisappear {
            session.stop()
        }
    }

    private var keycapFill: Color {
        if session.isRecording {
            Theme.accentSoft
        } else if isEnabled && isHovered {
            Theme.controlHover
        } else {
            Theme.controlFill
        }
    }
}
