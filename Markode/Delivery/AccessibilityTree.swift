import AppKit
import ApplicationServices

/// Chromium-based apps (Electron, ChatGPT, …) build their accessibility tree only on request and
/// need a second or two for it. Without the tree neither the focused chat input nor the
/// conversation title can be read. `prepare` requests it and waits; `releaseAll` puts back every
/// switch that was changed, because the tree costs the target app some performance.
enum AccessibilityTree {
    private nonisolated static let switches = ["AXManualAccessibility", "AXEnhancedUserInterface"]
    private static var changed: [pid_t: [String]] = [:]

    static func prepare(_ app: NSRunningApplication) async {
        guard AXIsProcessTrusted(), let bundleURL = app.bundleURL else { return }
        let pid = app.processIdentifier
        let alreadyRequested = changed[pid] != nil

        let requested = await Task.detached(priority: .userInitiated) { () -> [String] in
            guard alreadyRequested || isChromiumBased(bundleURL) else { return [] }
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.25)
            guard !alreadyRequested else { return [] }
            return switches.filter { key in
                guard flag(application, key) != true else { return false }
                // ChatGPT reports an error for AXEnhancedUserInterface and still honors it.
                AXUIElementSetAttributeValue(application, key as CFString, kCFBooleanTrue)
                return true
            }
        }.value
        if !requested.isEmpty { changed[pid] = requested }
        guard changed[pid] != nil else { return }

        await Task.detached(priority: .userInitiated) {
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.25)
            let deadline = ContinuousClock.now + .seconds(4)
            while ContinuousClock.now < deadline, !hasWebContent(application) {
                try? await Task.sleep(for: .milliseconds(120))
            }
        }.value
    }

    static func releaseAll() {
        let pending = changed
        changed.removeAll()
        guard !pending.isEmpty else { return }
        Task.detached(priority: .utility) {
            for (pid, keys) in pending {
                let application = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(application, 0.25)
                for key in keys {
                    AXUIElementSetAttributeValue(application, key as CFString, kCFBooleanFalse)
                }
            }
        }
    }

    /// Chromium ships a "… (Renderer).app" helper, either next to its framework or inside it.
    private nonisolated static func isChromiumBased(_ bundleURL: URL) -> Bool {
        let fm = FileManager.default
        let frameworks = bundleURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        func hasRenderer(_ names: [String]) -> Bool { names.contains { $0.hasSuffix("(Renderer).app") } }
        guard let names = try? fm.contentsOfDirectory(atPath: frameworks.path) else { return false }
        if hasRenderer(names) { return true }
        return names.contains { name in
            guard name.hasSuffix(".framework") else { return false }
            let helpers = frameworks.appendingPathComponent("\(name)/Helpers").resolvingSymlinksInPath()
            return hasRenderer((try? fm.contentsOfDirectory(atPath: helpers.path)) ?? [])
        }
    }

    private nonisolated static func hasWebContent(_ application: AXUIElement) -> Bool {
        guard let window = copy(application, kAXFocusedWindowAttribute) ?? copy(application, kAXMainWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        var queue = [window as! AXUIElement]
        var index = 0
        while index < queue.count, index < 120 {
            let element = queue[index]
            index += 1
            let children = copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            if copy(element, kAXRoleAttribute) as? String == "AXWebArea" {
                if !children.isEmpty { return true }
                continue
            }
            queue.append(contentsOf: children)
        }
        return false
    }

    private nonisolated static func flag(_ element: AXUIElement, _ attribute: String) -> Bool? {
        (copy(element, attribute) as? NSNumber)?.boolValue
    }

    private nonisolated static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}
