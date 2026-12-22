import AppKit
import CoreGraphics
import MarkodeCore

enum WindowSnapshot {
    static func frontmostApp() -> AppContext? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        let ourPID = ProcessInfo.processInfo.processIdentifier
        if app.processIdentifier == ourPID || app.bundleIdentifier == Bundle.main.bundleIdentifier {
            return nil
        }
        let name = app.localizedName ?? app.bundleIdentifier ?? String(localized: "Unknown app")
        return AppContext(name: name, bundleID: app.bundleIdentifier)
    }

    nonisolated static func windows(on displayID: CGDirectDisplayID, scale: Double) -> [WindowContext] {
        let displayBounds = CGDisplayBounds(displayID)
        guard let entries = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        let ourPID = ProcessInfo.processInfo.processIdentifier
        var bundleIDByPID: [pid_t: String?] = [:]
        var appNameByPID: [pid_t: String?] = [:]
        var results: [WindowContext] = []

        for entry in entries {
            guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 0 else {
                continue
            }

            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0 else { continue }

            guard let pidNumber = entry[kCGWindowOwnerPID as String] as? NSNumber else {
                continue
            }
            let pid = pid_t(pidNumber.int32Value)
            guard pid != ourPID else { continue }

            guard let windowNumber = entry[kCGWindowNumber as String] as? NSNumber else {
                continue
            }

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

            guard bounds.width >= 40, bounds.height >= 40, bounds.intersects(displayBounds) else {
                continue
            }

            let pixelRect = PixelRect(
                CGRect(
                    x: (bounds.origin.x - displayBounds.origin.x) * scale,
                    y: (bounds.origin.y - displayBounds.origin.y) * scale,
                    width: bounds.size.width * scale,
                    height: bounds.size.height * scale
                )
            )
            guard !pixelRect.isEmpty else { continue }

            let bundleID: String?
            let fallbackName: String?
            if let cachedBundle = bundleIDByPID[pid], let cachedName = appNameByPID[pid] {
                bundleID = cachedBundle
                fallbackName = cachedName
            } else {
                let runningApp = NSRunningApplication(processIdentifier: pid)
                bundleID = runningApp?.bundleIdentifier
                fallbackName = runningApp?.localizedName
                bundleIDByPID[pid] = bundleID
                appNameByPID[pid] = fallbackName
            }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let appName = (ownerName?.isEmpty == false ? ownerName : nil)
                ?? fallbackName
                ?? String(localized: "Unknown app")

            let rawTitle = (entry[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle?.isEmpty == false) ? rawTitle : nil

            results.append(
                WindowContext(
                    windowID: windowNumber.uint32Value,
                    appName: appName,
                    bundleID: bundleID,
                    title: title,
                    frame: pixelRect
                )
            )
        }

        return results
    }
}
