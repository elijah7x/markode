import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import MarkodeCore

nonisolated struct InspectedTargetContext: Equatable, Sendable {
    var isRunning: Bool
    var hasVisibleWindow: Bool
    var windowTitle: String?
    var conversationTitle: String?
    var inputHint: String?
    var hasInputFocus: Bool
    var inspectedWithAccessibility: Bool
    var resolvedAppName: String

    /// Whether this inspection still shows the window and conversation the user confirmed.
    func showsSameTarget(as confirmed: InspectedTargetContext) -> Bool {
        isRunning
            && windowTitle == confirmed.windowTitle
            && (confirmed.conversationTitle == nil || conversationTitle == confirmed.conversationTitle)
    }
}

nonisolated struct DiscoveredTarget: Identifiable, Hashable, Sendable {
    var id: String
    var target: DeliveryTarget
    var isRunning: Bool
    var isKnownAgent: Bool
    var windowTitle: String?
}

private nonisolated struct ResolvedRunningTarget: Sendable {
    var pid: pid_t
    var appName: String
}

private nonisolated struct CGWindowInspectionResult: Sendable {
    var hasVisibleWindow: Bool
    var windowTitle: String?
}

private nonisolated struct AXInspectionResult: Sendable {
    var hasVisibleWindow: Bool
    var windowTitle: String?
    var conversationTitle: String?
    var inputHint: String?
    var hasInputFocus: Bool
}

enum TargetInspector {
    private nonisolated static let excludedDiscoveryBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.systempreferences",
    ]

    private nonisolated static let inputRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXComboBox",
    ]

    private nonisolated static let genericLabels: Set<String> = [
        "search",
        "settings",
        "preferences",
        "new chat",
        "new thread",
        "new conversation",
        "send",
        "close",
        "minimize",
        "zoom",
        "back",
        "forward",
        "reload",
        "refresh",
        "menu",
        "more",
        "help",
        "share",
        "copy",
        "paste",
        "cancel",
        "done",
        "ok",
        "edit",
        "delete",
        "home",
        "inbox",
        "sidebar",
        "toggle sidebar",
        "chats",
        "threads",
        "conversations",
        "recent",
        "history",
        "projects",
        "explorer",
        "files",
        "搜索",
        "设置",
        "新建对话",
        "发送",
        "关闭",
        "返回",
        "取消",
        "完成",
    ]

    static func discoverRunningTargets(tivanoStatus: TivanoAvailability) -> [DiscoveredTarget] {
        let windowTitlesByPID = frontmostWindowTitlesByPID()
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()

        // 1. Always include Tivano first.
        let preferredTivanoEdition: TivanoEdition? = switch tivanoStatus {
        case .ready(let edition), .unsupported(let edition):
            edition
        case .unknown, .notRunning:
            nil
        }
        let runningTivano = findRunningTivano(
            in: runningApps,
            preferredEdition: preferredTivanoEdition
        )
        let tivanoStatusRunning: Bool = switch tivanoStatus {
        case .ready, .unsupported:
            true
        case .unknown, .notRunning:
            false
        }
        let tivanoEntry = DiscoveredTarget(
            id: DeliveryTarget.tivano.id,
            target: .tivano,
            isRunning: runningTivano != nil || tivanoStatusRunning,
            isKnownAgent: true,
            windowTitle: runningTivano.flatMap { windowTitlesByPID[$0.processIdentifier] }
        )

        // 2. Running known agents in AgentCatalog order, deduplicated by lowercased bundleID.
        var seenBundleIDs: Set<String> = []
        var knownMatches: [(catalogIndex: Int, entry: DiscoveredTarget)] = []
        var otherCandidates: [DiscoveredTarget] = []

        for app in runningApps {
            guard app.processIdentifier != ownPID,
                  let bundleID = nonEmptyTrimmed(app.bundleIdentifier) else {
                continue
            }
            let lowered = bundleID.lowercased()
            if lowered == ownBundleID
                || AgentCatalog.isExcluded(bundleID: bundleID)
                || AgentCatalog.isTivano(bundleID: bundleID)
            {
                continue
            }
            guard seenBundleIDs.insert(lowered).inserted else { continue }

            let displayName = nonEmptyTrimmed(app.localizedName) ?? bundleID
            let deliveryTarget = DeliveryTarget.application(
                bundleID: bundleID,
                displayName: displayName
            )
            let windowTitle = windowTitlesByPID[app.processIdentifier]

            if let matched = AgentCatalog.match(bundleID: bundleID) {
                let orderIndex = AgentCatalog.all.firstIndex(of: matched) ?? Int.max
                let discovered = DiscoveredTarget(
                    id: deliveryTarget.id,
                    target: deliveryTarget,
                    isRunning: true,
                    isKnownAgent: true,
                    windowTitle: windowTitle
                )
                knownMatches.append((catalogIndex: orderIndex, entry: discovered))
            } else if !excludedDiscoveryBundleIDs.contains(lowered) {
                let discovered = DiscoveredTarget(
                    id: deliveryTarget.id,
                    target: deliveryTarget,
                    isRunning: true,
                    isKnownAgent: false,
                    windowTitle: windowTitle
                )
                otherCandidates.append(discovered)
            }
        }

        knownMatches.sort { lhs, rhs in
            if lhs.catalogIndex != rhs.catalogIndex {
                return lhs.catalogIndex < rhs.catalogIndex
            }
            return lhs.entry.target.displayName.localizedCaseInsensitiveCompare(rhs.entry.target.displayName)
                == .orderedAscending
        }

        otherCandidates.sort { lhs, rhs in
            lhs.target.displayName.localizedCaseInsensitiveCompare(rhs.target.displayName)
                == .orderedAscending
        }

        return [tivanoEntry] + knownMatches.map(\.entry) + otherCandidates
    }

    nonisolated static func inspect(
        target: DeliveryTarget,
        tivanoEdition: TivanoEdition?
    ) async -> InspectedTargetContext {
        guard let resolved = await resolveRunningTarget(
            target: target,
            tivanoEdition: tivanoEdition
        ) else {
            return InspectedTargetContext(
                isRunning: false,
                hasVisibleWindow: false,
                windowTitle: nil,
                conversationTitle: nil,
                inputHint: nil,
                hasInputFocus: false,
                inspectedWithAccessibility: false,
                resolvedAppName: target.displayName
            )
        }

        return await Task.detached(priority: .userInitiated) {
            let cgResult = Self.inspectCGWindow(for: resolved.pid)
            let axTrusted = AXIsProcessTrusted()
            let axResult: AXInspectionResult? = axTrusted
                ? Self.inspectAX(for: resolved.pid, appName: resolved.appName)
                : nil

            let summary = WindowContextParser.normalize(
                appName: resolved.appName,
                windowTitle: axResult?.windowTitle ?? cgResult.windowTitle,
                conversationTitle: axResult?.conversationTitle,
                inputHint: axResult?.inputHint
            )

            return InspectedTargetContext(
                isRunning: true,
                hasVisibleWindow: cgResult.hasVisibleWindow || (axResult?.hasVisibleWindow ?? false),
                windowTitle: summary.windowTitle,
                conversationTitle: summary.conversationTitle,
                inputHint: summary.inputHint,
                hasInputFocus: axResult?.hasInputFocus ?? false,
                inspectedWithAccessibility: axTrusted,
                resolvedAppName: resolved.appName
            )
        }.value
    }

    // MARK: - Running Target Resolution (MainActor)

    private static func findRunningTivano(
        in runningApps: [NSRunningApplication],
        preferredEdition: TivanoEdition?
    ) -> NSRunningApplication? {
        let candidateBundleIDs = DeliveryCoordinator.bundleIdentifiers(
            for: .tivano,
            preferredTivano: preferredEdition
        )
        for bundleID in candidateBundleIDs {
            let lowered = bundleID.lowercased()
            if let match = runningApps.first(where: { $0.bundleIdentifier?.lowercased() == lowered }) {
                return match
            }
        }
        return runningApps.first { app in
            guard let bundleID = app.bundleIdentifier else { return false }
            return AgentCatalog.isTivano(bundleID: bundleID)
        }
    }

    /// Makes the target's window content readable before inspecting it. Tivano has its own channel.
    static func prepare(_ target: DeliveryTarget) async {
        guard case .application(let bundleID, _) = target, let app = runningApplication(for: bundleID) else {
            return
        }
        await AccessibilityTree.prepare(app)
    }

    private static func resolveRunningTarget(
        target: DeliveryTarget,
        tivanoEdition: TivanoEdition?
    ) -> ResolvedRunningTarget? {
        switch target {
        case .tivano:
            let candidateBundleIDs = DeliveryCoordinator.bundleIdentifiers(
                for: .tivano,
                preferredTivano: tivanoEdition
            )
            for bundleID in candidateBundleIDs {
                if let app = runningApplication(for: bundleID) {
                    let name = nonEmptyTrimmed(app.localizedName) ?? target.displayName
                    return ResolvedRunningTarget(pid: app.processIdentifier, appName: name)
                }
            }
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                !$0.isTerminated && ($0.bundleIdentifier.map(AgentCatalog.isTivano(bundleID:)) ?? false)
            }) {
                let name = nonEmptyTrimmed(app.localizedName) ?? target.displayName
                return ResolvedRunningTarget(pid: app.processIdentifier, appName: name)
            }
            return nil

        case .application(let bundleID, let displayName):
            guard let app = runningApplication(for: bundleID) else {
                return nil
            }
            let name = nonEmptyTrimmed(app.localizedName) ?? displayName
            return ResolvedRunningTarget(pid: app.processIdentifier, appName: name)
        }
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

    // MARK: - CGWindowList Inspection

    private nonisolated static func frontmostWindowTitlesByPID() -> [pid_t: String] {
        guard let entries = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return [:]
        }

        var titlesByPID: [pid_t: String] = [:]
        for entry in entries {
            guard isEligibleLayerZeroWindow(entry),
                  let pidNumber = entry[kCGWindowOwnerPID as String] as? NSNumber else {
                continue
            }
            let pid = pid_t(pidNumber.int32Value)
            guard titlesByPID[pid] == nil else { continue }
            if let title = nonEmptyTrimmed(entry[kCGWindowName as String] as? String) {
                titlesByPID[pid] = title
            }
        }
        return titlesByPID
    }

    private nonisolated static func inspectCGWindow(for pid: pid_t) -> CGWindowInspectionResult {
        guard let entries = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return CGWindowInspectionResult(hasVisibleWindow: false, windowTitle: nil)
        }

        var hasVisible = false
        var title: String?
        for entry in entries {
            guard isEligibleLayerZeroWindow(entry),
                  let pidNumber = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  pid_t(pidNumber.int32Value) == pid else {
                continue
            }
            hasVisible = true
            if title == nil, let candidate = nonEmptyTrimmed(entry[kCGWindowName as String] as? String) {
                title = candidate
                break
            }
        }
        return CGWindowInspectionResult(hasVisibleWindow: hasVisible, windowTitle: title)
    }

    private nonisolated static func isEligibleLayerZeroWindow(_ entry: [String: Any]) -> Bool {
        guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue,
              layer == 0 else {
            return false
        }
        let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
        guard alpha > 0 else { return false }

        guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
            return false
        }
        return bounds.width >= 120 && bounds.height >= 100
    }

    // MARK: - Accessibility Inspection (Off-Main)

    nonisolated static func isEditableInput(_ element: AXUIElement) -> Bool {
        guard let role = axString(element, attribute: kAXRoleAttribute),
              inputRoles.contains(role),
              axString(element, attribute: kAXSubroleAttribute) != "AXSearchField",
              axBool(element, attribute: kAXEnabledAttribute) != false,
              axBool(element, attribute: "AXEditable") != false else { return false }
        for key in [kAXDescriptionAttribute, kAXTitleAttribute, kAXPlaceholderValueAttribute] {
            guard let label = axString(element, attribute: key)?.lowercased() else { continue }
            if label.contains("terminal") || label.contains("终端")
                || label == "search" || label == "搜索" { return false }
        }
        return true
    }

    private nonisolated static func inspectAX(for pid: pid_t, appName: String) -> AXInspectionResult {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)

        let windowElement = axElement(appElement, attribute: kAXFocusedWindowAttribute)
            ?? axElement(appElement, attribute: kAXMainWindowAttribute)

        let axWindowTitle = windowElement.flatMap { axString($0, attribute: kAXTitleAttribute) }

        var hasInputFocus = false
        var rawInputHint: String?
        let focusedElement = axElement(appElement, attribute: kAXFocusedUIElementAttribute)
            ?? windowElement.flatMap { axElement($0, attribute: kAXFocusedUIElementAttribute) }

        if let focusedElement, isEditableInput(focusedElement) {
            hasInputFocus = true
            rawInputHint = axString(focusedElement, attribute: kAXPlaceholderValueAttribute)
                ?? axString(focusedElement, attribute: kAXDescriptionAttribute)
                ?? axString(focusedElement, attribute: kAXTitleAttribute)
        }

        let conversationTitle: String? = windowElement.flatMap {
            extractConversationTitle(from: $0, appName: appName)
        }

        return AXInspectionResult(
            hasVisibleWindow: windowElement != nil,
            windowTitle: axWindowTitle,
            conversationTitle: conversationTitle,
            inputHint: rawInputHint,
            hasInputFocus: hasInputFocus
        )
    }

    private nonisolated static let skippedContainerRoles: Set<String> = [
        "AXOutline",
        "AXTable",
        "AXList",
        "AXScrollArea",
        "AXSidebar",
        "AXMenu",
        "AXMenuBar",
    ]

    private nonisolated static let skippedContainerSubroles: Set<String> = [
        "AXLandmarkNavigation",
        "AXOutlineRow",
        "AXSectionList",
        "AXSidebar",
    ]

    private nonisolated static func extractConversationTitle(
        from windowElement: AXUIElement,
        appName: String
    ) -> String? {
        let maxVisited = 90
        let deadline = ContinuousClock.now + .milliseconds(150)
        let appNameLowered = appName.lowercased()
        let windowFrame = axFrame(windowElement)

        var queue: [(element: AXUIElement, inTabGroup: Bool, inHeaderOrToolbar: Bool)] = [
            (element: windowElement, inTabGroup: false, inHeaderOrToolbar: false),
        ]
        var cursor = 0
        var visited = 0

        var headerHeadingCandidate: String?
        var selectedTabCandidate: String?

        while cursor < queue.count, visited < maxVisited, ContinuousClock.now < deadline {
            let current = queue[cursor]
            cursor += 1
            visited += 1

            let role = axString(current.element, attribute: kAXRoleAttribute)
            let subrole = axString(current.element, attribute: kAXSubroleAttribute)

            // Never descend into sidebars, navigation landmarks, lists, or scrollable message bodies.
            if cursor > 1 {
                if let role, skippedContainerRoles.contains(role) {
                    continue
                }
                if let subrole, skippedContainerSubroles.contains(subrole) {
                    continue
                }
                if let windowFrame,
                   let elementFrame = axFrame(current.element),
                   isLikelySidebarElement(elementFrame, in: windowFrame)
                {
                    continue
                }
            }

            let nextInTabGroup = current.inTabGroup || role == "AXTabGroup"
            let nextInHeader = current.inHeaderOrToolbar
                || role == "AXToolbar"
                || role == "AXHeader"
                || subrole == "AXHeader"
                || subrole == "AXLandmarkBanner"

            if let role, !isTinyElement(current.element) {
                let inTopBand = isInWindowTopBand(current.element, windowFrame: windowFrame)
                if current.inHeaderOrToolbar, role == "AXHeading", inTopBand, headerHeadingCandidate == nil {
                    let raw = axString(current.element, attribute: kAXTitleAttribute)
                        ?? axString(current.element, attribute: kAXValueAttribute)
                        ?? axString(current.element, attribute: kAXDescriptionAttribute)
                    if let candidate = validConversationLabel(raw, appNameLowered: appNameLowered) {
                        headerHeadingCandidate = candidate
                    }
                } else if current.inTabGroup,
                          (role == "AXRadioButton" || role == "AXTabButton"),
                          inTopBand,
                          selectedTabCandidate == nil,
                          isSelectedAXElement(current.element)
                {
                    let raw = axString(current.element, attribute: kAXTitleAttribute)
                        ?? axString(current.element, attribute: kAXDescriptionAttribute)
                        ?? axString(current.element, attribute: kAXValueAttribute)
                    if let candidate = validConversationLabel(raw, appNameLowered: appNameLowered) {
                        selectedTabCandidate = candidate
                    }
                }
            }

            let remainingBudget = maxVisited - queue.count
            if remainingBudget > 0, let children = axChildren(current.element) {
                for child in children.prefix(remainingBudget) {
                    queue.append(
                        (
                            element: child,
                            inTabGroup: nextInTabGroup,
                            inHeaderOrToolbar: nextInHeader
                        )
                    )
                }
            }
        }

        return headerHeadingCandidate ?? selectedTabCandidate
    }

    private nonisolated static func isLikelySidebarElement(_ elementFrame: CGRect, in windowFrame: CGRect) -> Bool {
        guard windowFrame.width >= 600, elementFrame.width > 0 else { return false }
        let sidebarCutoff = windowFrame.minX + windowFrame.width * 0.28
        return elementFrame.maxX <= sidebarCutoff
    }

    private nonisolated static func isInWindowTopBand(_ element: AXUIElement, windowFrame: CGRect?) -> Bool {
        guard let windowFrame, let frame = axFrame(element) else {
            return true
        }
        return frame.minY <= windowFrame.minY + 140
    }

    private nonisolated static func axFrame(_ element: AXUIElement) -> CGRect? {
        guard let origin = axPosition(element), let size = axSize(element) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private nonisolated static func axPosition(_ element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = value as! AXValue
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    private nonisolated static func validConversationLabel(
        _ raw: String?,
        appNameLowered: String
    ) -> String? {
        guard let trimmed = nonEmptyTrimmed(raw), trimmed.count >= 2 else {
            return nil
        }
        let lowered = trimmed.lowercased()
        if lowered == appNameLowered || genericLabels.contains(lowered) {
            return nil
        }
        return trimmed
    }

    private nonisolated static func isTinyElement(_ element: AXUIElement) -> Bool {
        guard let size = axSize(element) else { return false }
        return (size.width <= 0 || size.height <= 0) || (size.width < 18 && size.height < 18)
    }

    private nonisolated static func isSelectedAXElement(_ element: AXUIElement) -> Bool {
        if let selected = axBool(element, attribute: kAXSelectedAttribute), selected {
            return true
        }
        if let numericValue = axInt(element, attribute: kAXValueAttribute), numericValue == 1 {
            return true
        }
        return false
    }

    private nonisolated static func axElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private nonisolated static func axChildren(_ element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else {
            return nil
        }
        return children
    }

    private nonisolated static func axString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let text = value as? String else {
            return nil
        }
        return nonEmptyTrimmed(text)
    }

    private nonisolated static func axBool(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        if let flag = value as? Bool {
            return flag
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private nonisolated static func axInt(_ element: AXUIElement, attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let number = value as? NSNumber else {
            return nil
        }
        return number.intValue
    }

    private nonisolated static func axSize(_ element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = value as! AXValue
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    private nonisolated static func nonEmptyTrimmed(_ string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
