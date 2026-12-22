import AppKit
import AppUpdateKit
import MarkodeCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?

    func applicationWillFinishLaunching(_ notification: Notification) {
        MainMenu.install(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: {
               !$0.isTerminated && $0.processIdentifier != NSRunningApplication.current.processIdentifier
           }) {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: id)
            existing.activate()
            NSApp.terminate(nil)
            return
        }

        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }

        MainMenu.ensureDictationMenuItem()

        let store: FragmentStore
        do {
            store = try FragmentStore(root: FragmentStore.defaultRoot())
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = String(localized: "Markode can't open its data folder.")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: String(localized: "Quit"))
            NSApp.activate()
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        MarkodeUpdates.updater.consumeLaunchMarker()

        let preferences = Preferences()
        let appModel = AppModel(store: store, preferences: preferences)
        self.model = appModel
        appModel.start()
        appModel.openTray()
    }

    @objc func newCapture(_ sender: Any?) {
        if let tray = TrayController.shared {
            tray.startCapture()
        } else {
            model?.startMarking()
        }
    }

    @objc func openMainWindow(_ sender: Any?) {
        model?.openTray()
    }

    @objc func openSettings(_ sender: Any?) {
        model?.toggleSettings()
    }

    @objc func openAbout(_ sender: Any?) {
        model?.openSettings(section: .about)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        model?.checkForUpdates()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard model?.isMarking != true else { return false }
        let hasVisibleTitledWindow = sender.windows.contains {
            $0.isVisible && $0.styleMask.contains(.titled)
        }
        if !flag || !hasVisibleTitledWindow {
            model?.openTray()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private var waitingForWrites = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.hasUnsavedDraft {
            model.showUnsavedDraftWarning()
            return .terminateCancel
        }
        guard !waitingForWrites else { return .terminateLater }
        waitingForWrites = true
        for window in sender.windows {
            window.makeFirstResponder(nil)
            window.endEditing(for: nil)
        }
        Task {
            let flush = Task { await model.flushPendingWork() }
            let timeout = Task {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                flush.cancel()
            }
            await flush.value
            timeout.cancel()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        if model != nil { MarkodeUpdates.updater.installStagedOnQuit() }
    }
}
