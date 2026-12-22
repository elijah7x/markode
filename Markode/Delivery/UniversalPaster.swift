import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MarkodeCore

nonisolated enum UniversalPasteError: Error, Sendable {
    case unverifiedTarget
    case clipboardChanged
    case afterImages
    case eventFailed
}

nonisolated enum PasteResult: Sendable {
    case confirmed, unconfirmed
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
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Marks the write as transient only for automatic copies: clipboard managers skip those,
    /// while a copy the user asked for belongs in their history.
    static func copyText(_ text: String, automatic: Bool = false) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return false }
        if automatic { item.setData(Data(), forType: transient) }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([item])
    }

    /// Pastes only while the target still shows the window and conversation in `confirmed`.
    static func paste(
        bundle: ExportedBundle,
        to target: DeliveryTarget,
        confirmed: InspectedTargetContext?
    ) async throws -> PasteResult {
        guard let confirmed, case .application(let bundleID, _) = target,
              AccessibilityPermission.isGranted, !AgentCatalog.isExcluded(bundleID: bundleID),
              let app = runningApplication(for: bundleID) else {
            throw UniversalPasteError.unverifiedTarget
        }
        let pid = app.processIdentifier
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.1)
        await AccessibilityTree.prepare(app)
        guard let window = axElement(application, attribute: kAXFocusedWindowAttribute)
            ?? axElement(application, attribute: kAXMainWindowAttribute) else {
            throw UniversalPasteError.unverifiedTarget
        }
        // Some apps leave the title empty; the window element itself still pins the target.
        let title = axString(window, attribute: kAXTitleAttribute)
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.bundleIdentifier ?? bundleID)
        if app.isHidden { app.unhide() }
        app.activate()
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)

        func focusedInput() -> AXUIElement? {
            guard let current = axElement(application, attribute: kAXFocusedWindowAttribute),
                  CFEqual(current, window), axString(current, attribute: kAXTitleAttribute) == title,
                  let input = axElement(application, attribute: kAXFocusedUIElementAttribute)
                    ?? axElement(current, attribute: kAXFocusedUIElementAttribute),
                  TargetInspector.isEditableInput(input),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
            return input
        }

        let deadline = ContinuousClock.now + .milliseconds(2500)
        var candidate = focusedInput()
        while candidate == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
            candidate = focusedInput()
        }
        guard let input = candidate else { throw UniversalPasteError.unverifiedTarget }

        let board = NSPasteboard.general
        let originalCount = board.changeCount
        let snapshot = PasteboardSnapshot.capture(from: board)
        var ownedCount: Int?
        var sentImages = false
        defer {
            if let ownedCount { snapshot.restoreIfUnchanged(expectedChangeCount: ownedCount) }
        }

        func writeAndPaste(_ items: [NSPasteboardItem]) async throws {
            let latest = await TargetInspector.inspect(target: target, tivanoEdition: nil)
            guard latest.showsSameTarget(as: confirmed) else {
                throw UniversalPasteError.unverifiedTarget
            }
            let key = pasteKey()
            guard board.changeCount == (ownedCount ?? originalCount) else {
                throw UniversalPasteError.clipboardChanged
            }
            ownedCount = board.clearContents()
            guard board.writeObjects(items) else { throw UniversalPasteError.eventFailed }
            ownedCount = board.changeCount
            let current = focusedInput()
            guard board.changeCount == ownedCount else { throw UniversalPasteError.clipboardChanged }
            guard let current, CFEqual(current, input) else { throw UniversalPasteError.unverifiedTarget }
            try postCommandV(key)
        }

        do {
            if !bundle.attachmentURLs.isEmpty {
                let files = try bundle.attachmentURLs.map { url in
                    let item = NSPasteboardItem()
                    guard item.setString(url.absoluteString, forType: .fileURL),
                          item.setData(Data(), forType: transient) else { throw UniversalPasteError.eventFailed }
                    return item
                }
                try await writeAndPaste(files)
                sentImages = true
                try await Task.sleep(for: .milliseconds(240))
            }

            let text = NSPasteboardItem()
            guard text.setString(bundle.promptText, forType: .string),
                  text.setData(Data(), forType: transient) else { throw UniversalPasteError.eventFailed }
            let before = axString(input, attribute: kAXValueAttribute)
            let expected = comparable(bundle.promptText)
            try await writeAndPaste([text])
            let timeout = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < timeout {
                if let before, let after = axString(input, attribute: kAXValueAttribute),
                   before != after, comparable(after).contains(expected) { return .confirmed }
                if Task.isCancelled {
                    await Task.detached { try? await Task.sleep(until: timeout, clock: .continuous) }.value
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return .unconfirmed
        } catch {
            if sentImages { throw UniversalPasteError.afterImages }
            throw error
        }
    }

    /// Rich composers re-wrap lines and turn backticks into code spans, so compare without them.
    private static func comparable(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace && $0 != "`" })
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

    private static func pasteKey() -> CGKeyCode {
        let fallback = CGKeyCode(kVK_ANSI_V)
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        return withExtendedLifetime(source) {
            guard let bytes = CFDataGetBytePtr(data) else { return fallback }
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            for key in UInt16(0)...127 {
                var state: UInt32 = 0
                var length = 0
                var character: UniChar = 0
                let status = UCKeyTranslate(
                    layout, key, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, 1, &length, &character
                )
                if status == noErr, length == 1, character == 0x76 { return key }
            }
            return fallback
        }
    }

    private static func postCommandV(_ key: CGKeyCode) throws {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(
                  keyboardEventSource: source,
                  virtualKey: key,
                  keyDown: true
              ),
              let keyUp = CGEvent(
                  keyboardEventSource: source,
                  virtualKey: key,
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
