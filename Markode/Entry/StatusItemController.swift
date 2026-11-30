import AppKit

final class StatusItemController: NSObject, NSMenuDelegate {
    private weak var model: AppModel?
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    init(model: AppModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            let image = NSImage(
                systemSymbolName: "viewfinder",
                accessibilityDescription: String(localized: "Markode")
            )
            image?.isTemplate = true
            button.image = image
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let model else { return }

        let markBase = String(localized: "Mark Screen")
        let markTitle = model.preferences.hotkeyEnabled
            ? "\(markBase)  \(model.preferences.hotkey.displayString)"
            : markBase

        let markItem = NSMenuItem(
            title: markTitle,
            action: #selector(markScreen(_:)),
            keyEquivalent: ""
        )
        markItem.target = self
        menu.addItem(markItem)

        let trayItem = NSMenuItem(
            title: String(localized: "Open Tray (\(model.stagedCount))"),
            action: #selector(openTray(_:)),
            keyEquivalent: ""
        )
        trayItem.target = self
        menu.addItem(trayItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: String(localized: "Settings…"),
            action: #selector(openSettings(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: String(localized: "Quit Markode"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quitItem)
    }

    @objc private func markScreen(_ sender: Any?) {
        model?.startMarking()
    }

    @objc private func openTray(_ sender: Any?) {
        model?.openTray()
    }

    @objc private func openSettings(_ sender: Any?) {
        model?.openSettings()
    }
}
