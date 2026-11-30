import AppKit
import SwiftUI

final class TrayController {
    private weak var model: AppModel?
    private var panel: NSPanel?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let panel = ensurePanel()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        Task {
            await model?.refreshTivano()
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 600),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.title = String(localized: "Markode Tray")
        newPanel.level = .floating
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.minSize = NSSize(width: 380, height: 420)
        newPanel.center()
        newPanel.setFrameAutosaveName("MarkodeTray")

        if let model {
            newPanel.contentView = NSHostingView(
                rootView: TrayView().environment(model)
            )
        }

        self.panel = newPanel
        return newPanel
    }
}
