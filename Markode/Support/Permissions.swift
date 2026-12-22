import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

nonisolated enum MarkodePermissionKind: String, CaseIterable, Identifiable, Sendable {
    case screenRecording
    case accessibility

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screenRecording:
            String(localized: "Screen Recording")
        case .accessibility:
            String(localized: "Accessibility")
        }
    }

    var rationale: String {
        switch self {
        case .screenRecording:
            String(localized: "Needed to capture and mark the screen.")
        case .accessibility:
            String(localized: "Markode needs access to paste drafts into other apps and read the target window and conversation title so you can confirm them.")
        }
    }

    var systemImage: String {
        switch self {
        case .screenRecording:
            "rectangle.dashed.badge.record"
        case .accessibility:
            "accessibility"
        }
    }

    var systemSettingsURL: URL {
        switch self {
        case .screenRecording:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        }
    }

    var requiresRelaunchHint: Bool {
        switch self {
        case .screenRecording:
            true
        case .accessibility:
            false
        }
    }
}

nonisolated enum ScreenRecordingPermission {
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    @MainActor
    static func openSystemSettings() {
        NSWorkspace.shared.open(MarkodePermissionKind.screenRecording.systemSettingsURL)
    }
}

nonisolated enum AccessibilityPermission {
    static var isGranted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestPrompt() -> Bool {
        // Equivalent to kAXTrustedCheckOptionPrompt; avoids Swift 6 concurrency error on the C global.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    static func openSystemSettings() {
        NSWorkspace.shared.open(MarkodePermissionKind.accessibility.systemSettingsURL)
    }
}
