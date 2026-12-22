import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MarkodeCore

nonisolated enum UniversalPasteError: Error, Sendable {
    case accessibilityDenied
    case notRunning(String)
    case noVisibleWindow(String)
    case noEditableInput(String)
    case focusChanged(String)
    case activationTimedOut(String)
    case eventFailed
}

private struct PasteboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    static func capture(from pasteboard: NSPasteboard = .general) -> PasteboardSnapshot {
        let captured: [[(NSPasteboard.PasteboardType, Data)]] = (pasteboard.pasteboardItems ?? []).compactMap { item in
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                if let data = item.data(forType: type) {
                    entries.append((type, data))
                }
            }
            return entries.isEmpty ? nil : entries
        }
        return PasteboardSnapshot(items: captured)
    }

    func restore(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let rebuilt: [NSPasteboardItem] = items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(rebuilt)
    }

    func restoreIfUnchanged(expectedChangeCount: Int, pasteboard: NSPasteboard = .general) {
        guard pasteboard.changeCount == expectedChangeCount else { return }
        restore(to: pasteboard)
    }
}

enum UniversalPaster {
    static func paste(
        bundle: ExportedBundle,
        to bundleID: String,
        appName: String,
        mode: AgentPasteMode
    ) async throws {
        guard AccessibilityPermission.isGranted else {
            throw UniversalPasteError.accessibilityDenied
        }
        guard let app = runningApplication(for: bundleID) else {
            throw UniversalPasteError.notRunning(appName)
        }

        let pasteboard = NSPasteboard.general
        let resolvedBundleID = app.bundleIdentifier ?? bundleID
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: resolvedBundleID)
        if app.isHidden {
            app.unhide()
        }
        _ = app.activate()
        raiseFocusedOrMainWindow(for: app.processIdentifier)

        let expectedLowered = resolvedBundleID.lowercased()
        let deadline = ContinuousClock.now + .milliseconds(500)
        var isFrontmost = isFrontmostApplication(bundleIDLowered: expectedLowered)
        while !isFrontmost && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(40))
            isFrontmost = isFrontmostApplication(bundleIDLowered: expectedLowered)
        }

        guard isFrontmost else {
            throw UniversalPasteError.activationTimedOut(appName)
        }

        try? await Task.sleep(for: .milliseconds(120))

        guard isFrontmostApplication(bundleIDLowered: expectedLowered) else {
            throw UniversalPasteError.focusChanged(appName)
        }

        try verifyTargetFocus(for: app.processIdentifier, appName: appName, mode: mode)

        // Capture the user's clipboard only right before Markode writes to it.
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        var lastWrittenChangeCount: Int?

        if mode == .richDraft && !bundle.attachmentURLs.isEmpty {
            guard isFrontmostApplication(bundleIDLowered: expectedLowered) else {
                throw UniversalPasteError.focusChanged(appName)
            }
            pasteboard.clearContents()
            pasteboard.writeObjects(bundle.attachmentURLs as [NSURL])
            lastWrittenChangeCount = pasteboard.changeCount
            do {
                try postCommandV()
            } catch {
                if let expected = lastWrittenChangeCount {
                    snapshot.restoreIfUnchanged(expectedChangeCount: expected, pasteboard: pasteboard)
                }
                throw error
            }
            try? await Task.sleep(for: .milliseconds(240))
        }

        guard isFrontmostApplication(bundleIDLowered: expectedLowered) else {
            if let expected = lastWrittenChangeCount {
                snapshot.restoreIfUnchanged(expectedChangeCount: expected, pasteboard: pasteboard)
            }
            throw UniversalPasteError.focusChanged(appName)
        }

        if mode == .richDraft {
            do {
                try verifyTargetFocus(for: app.processIdentifier, appName: appName, mode: mode)
            } catch {
                if let expected = lastWrittenChangeCount {
                    snapshot.restoreIfUnchanged(expectedChangeCount: expected, pasteboard: pasteboard)
                }
                throw error
            }
        }

        pasteboard.clearContents()
        pasteboard.setString(bundle.promptText, forType: .string)
        let finalChangeCount = pasteboard.changeCount
        do {
            // Drafts only: paste into the composer, never post Return/Enter.
            try postCommandV()
        } catch {
            snapshot.restoreIfUnchanged(expectedChangeCount: finalChangeCount, pasteboard: pasteboard)
            throw error
        }

        Task {
            try? await Task.sleep(for: .milliseconds(650))
            snapshot.restoreIfUnchanged(expectedChangeCount: finalChangeCount)
        }
    }

    @discardableResult
    static func copyDraftAndActivate(bundle: ExportedBundle, bundleID: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(bundle.promptText, forType: .string)
        return activateApp(bundleID: bundleID)
    }

    @discardableResult
    static func activateApp(bundleID: String) -> Bool {
        guard let app = runningApplication(for: bundleID) else {
            return false
        }
        let resolvedBundleID = app.bundleIdentifier ?? bundleID
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: resolvedBundleID)
        if app.isHidden {
            app.unhide()
        }
        let activated = app.activate()
        raiseFocusedOrMainWindow(for: app.processIdentifier)
        return activated
    }

    private static func runningApplication(for bundleID: String) -> NSRunningApplication? {
        if let exact = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID)
            .first(where: { !$0.isTerminated })
        {
            return exact
        }
        let lowered = bundleID.lowercased()
        return NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.bundleIdentifier?.lowercased() == lowered
        }
    }

    private static func raiseFocusedOrMainWindow(for pid: pid_t) {
        guard AXIsProcessTrusted() else { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        let windowElement = axElement(appElement, attribute: kAXFocusedWindowAttribute)
            ?? axElement(appElement, attribute: kAXMainWindowAttribute)
        if let windowElement {
            _ = AXUIElementPerformAction(windowElement, kAXRaiseAction as CFString)
        }
    }

    private static let editableComposerRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXComboBox",
        "AXWebArea",
    ]

    private static func isFrontmostApplication(bundleIDLowered: String) -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() == bundleIDLowered
    }

    private static func verifyTargetFocus(
        for pid: pid_t,
        appName: String,
        mode: AgentPasteMode
    ) throws {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)

        let windowElement = axElement(appElement, attribute: kAXFocusedWindowAttribute)
            ?? axElement(appElement, attribute: kAXMainWindowAttribute)
        guard let windowElement else {
            throw UniversalPasteError.noVisibleWindow(appName)
        }

        guard mode == .richDraft else {
            return
        }

        let focusedElement = axElement(appElement, attribute: kAXFocusedUIElementAttribute)
            ?? axElement(windowElement, attribute: kAXFocusedUIElementAttribute)
        guard let focusedElement,
              let role = axString(focusedElement, attribute: kAXRoleAttribute),
              editableComposerRoles.contains(role) else {
            throw UniversalPasteError.noEditableInput(appName)
        }

        if let subrole = axString(focusedElement, attribute: kAXSubroleAttribute),
           subrole == "AXSearchField" {
            throw UniversalPasteError.noEditableInput(appName)
        }
    }

    private static func axString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let text = value as? String else {
            return nil
        }
        return text
    }

    private static func axElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private static func postCommandV() throws {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(
                  keyboardEventSource: source,
                  virtualKey: CGKeyCode(kVK_ANSI_V),
                  keyDown: true
              ),
              let keyUp = CGEvent(
                  keyboardEventSource: source,
                  virtualKey: CGKeyCode(kVK_ANSI_V),
                  keyDown: false
              ) else {
            throw UniversalPasteError.eventFailed
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
    }
}
