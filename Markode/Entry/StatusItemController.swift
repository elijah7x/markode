import AppKit
import AppUpdateKit

final class StatusItemController: NSObject, NSMenuDelegate {
    private weak var model: AppModel?
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    init(model: AppModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = SwallowIcon.menuBarTemplateImage(size: 18)
            button.image?.accessibilityDescription = String(localized: "Markode")
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let model else { return }

        let markBase = String(localized: "New Capture")
        let markItem: NSMenuItem
        if model.preferences.hotkeyEnabled && !model.hotkeyRegistrationFailed {
            let shortcut = model.preferences.hotkey
            if let keyEquivalent = shortcut.menuKeyEquivalent {
                markItem = NSMenuItem(
                    title: markBase,
                    action: #selector(markScreen(_:)),
                    keyEquivalent: keyEquivalent
                )
                markItem.keyEquivalentModifierMask = shortcut.menuModifierMask
            } else {
                markItem = NSMenuItem(
                    title: shortcut.newCaptureTitle,
                    action: #selector(markScreen(_:)),
                    keyEquivalent: ""
                )
            }
        } else {
            markItem = NSMenuItem(
                title: markBase,
                action: #selector(markScreen(_:)),
                keyEquivalent: ""
            )
        }
        markItem.target = self
        menu.addItem(markItem)

        let trayItem = NSMenuItem(
            title: String(localized: "Open Markode (\(model.stagedCount))"),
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

        let updateItem: NSMenuItem
        if case .ready = MarkodeUpdates.updater.phase {
            updateItem = NSMenuItem(
                title: String(localized: "Restart to Update"),
                action: #selector(installUpdateNow(_:)),
                keyEquivalent: ""
            )
        } else if case .available = MarkodeUpdates.checker.state {
            updateItem = NSMenuItem(
                title: String(localized: "Update Available…"),
                action: #selector(openUpdateSettings(_:)),
                keyEquivalent: ""
            )
        } else {
            updateItem = NSMenuItem(
                title: String(localized: "Check for Updates…"),
                action: #selector(checkForUpdates(_:)),
                keyEquivalent: ""
            )
        }
        updateItem.target = self
        menu.addItem(updateItem)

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

    @objc private func checkForUpdates(_ sender: Any?) {
        model?.checkForUpdates()
    }

    @objc private func openUpdateSettings(_ sender: Any?) {
        model?.openSettings(section: .about)
    }

    @objc private func installUpdateNow(_ sender: Any?) {
        model?.installUpdateNow()
    }
}

private extension Shortcut {
    var menuKeyEquivalent: String? {
        switch keyCode {
        case 36, 76:
            return "\r"
        case 48:
            return "\t"
        case 49:
            return " "
        case 51, 53, 117, 123...126:
            return nil
        default:
            guard keyLabel.count == 1 else { return nil }
            return keyLabel.lowercased()
        }
    }

    var menuModifierMask: NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if (modifiers & Self.controlBit) != 0 { mask.insert(.control) }
        if (modifiers & Self.optionBit) != 0 { mask.insert(.option) }
        if (modifiers & Self.shiftBit) != 0 { mask.insert(.shift) }
        if (modifiers & Self.cmdBit) != 0 { mask.insert(.command) }
        return mask
    }
}
