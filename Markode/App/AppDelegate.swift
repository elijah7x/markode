import AppKit
import MarkodeCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install(target: self)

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

        let preferences = Preferences()
        let appModel = AppModel(store: store, preferences: preferences)
        self.model = appModel
        appModel.start()

        if !ScreenRecordingPermission.isGranted {
            appModel.openSettings()
        }
    }

    @objc func openSettings(_ sender: Any?) {
        model?.openSettings()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
