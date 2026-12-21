import AppKit

enum MainMenu {
    static func install(target: AppDelegate) {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        appMenuItem.title = "Markode"
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(
            title: String(localized: "About Markode"),
            action: #selector(AppDelegate.openAbout(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = target
        appMenu.addItem(aboutItem)
        let checkForUpdatesItem = NSMenuItem(
            title: String(localized: "Check for Updates…"),
            action: #selector(AppDelegate.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        checkForUpdatesItem.target = target
        appMenu.addItem(checkForUpdatesItem)
        appMenu.addItem(.separator())
        let newCaptureItem = NSMenuItem(
            title: String(localized: "New Capture"),
            action: #selector(AppDelegate.newCapture(_:)),
            keyEquivalent: ""
        )
        newCaptureItem.target = target
        appMenu.addItem(newCaptureItem)
        let settingsItem = NSMenuItem(
            title: String(localized: "Settings…"),
            action: #selector(AppDelegate.openSettings(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = target
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: String(localized: "Quit Markode"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenuItem.title = editMenu.title
        editMenu.addItem(
            withTitle: String(localized: "Undo"),
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        let redoItem = NSMenuItem(
            title: String(localized: "Redo"),
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: String(localized: "Cut"),
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        editMenu.addItem(
            withTitle: String(localized: "Copy"),
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        editMenu.addItem(
            withTitle: String(localized: "Paste"),
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        editMenu.addItem(
            withTitle: String(localized: "Delete"),
            action: #selector(NSText.delete(_:)),
            keyEquivalent: ""
        )
        editMenu.addItem(
            withTitle: String(localized: "Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: String(localized: "Window"))
        windowMenuItem.title = windowMenu.title
        windowMenu.addItem(
            withTitle: String(localized: "Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: String(localized: "Zoom"),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowMenu.addItem(.separator())
        let markodeWindowItem = NSMenuItem(
            title: String(localized: "Markode"),
            action: #selector(AppDelegate.openMainWindow(_:)),
            keyEquivalent: "0"
        )
        markodeWindowItem.target = target
        windowMenu.addItem(markodeWindowItem)
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    static func ensureDictationMenuItem() {
        guard let editMenu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { submenu in
            submenu.items.contains { $0.action == #selector(NSText.paste(_:)) }
        }) else {
            return
        }

        let startDictation = Selector(("startDictation:"))
        guard !editMenu.items.contains(where: { $0.action == startDictation }) else {
            return
        }

        editMenu.addItem(.separator())
        editMenu.addItem(
            NSMenuItem(
                title: String(localized: "Start Dictation…"),
                action: startDictation,
                keyEquivalent: ""
            )
        )
    }
}
