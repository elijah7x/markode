import AppKit
import SwiftUI

final class SettingsController {
    private weak var model: AppModel?
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let window = ensureWindow()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = String(localized: "Markode Settings")
        newWindow.isReleasedWhenClosed = false

        if let model {
            newWindow.contentView = NSHostingView(
                rootView: SettingsView().environment(model)
            )
        }
        newWindow.center()

        self.window = newWindow
        return newWindow
    }
}
