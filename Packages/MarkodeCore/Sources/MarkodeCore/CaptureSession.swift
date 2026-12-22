import Foundation

public struct AppContext: Codable, Hashable, Sendable {
    public var name: String
    public var bundleID: String?

    public init(name: String, bundleID: String?) {
        self.name = name
        self.bundleID = bundleID
    }
}

public struct WindowContext: Codable, Hashable, Sendable {
    public var windowID: UInt32
    public var appName: String
    public var bundleID: String?
    /// nil or empty when macOS withholds the title.
    public var title: String?
    /// In the session's frame pixels; may extend beyond the frame.
    public var frame: PixelRect

    public init(
        windowID: UInt32,
        appName: String,
        bundleID: String?,
        title: String?,
        frame: PixelRect
    ) {
        self.windowID = windowID
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.frame = frame
    }
}

/// One frozen frame of one display.
public struct CaptureSession: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var frontmostApp: AppContext?
    public var frameSize: PixelSize
    /// Frame pixels per screen point (2.0 on Retina).
    public var scale: Double
    /// On-screen windows at capture time, front-most first. Stored sessions clear per-window titles.
    public var windows: [WindowContext]

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        frontmostApp: AppContext?,
        frameSize: PixelSize,
        scale: Double,
        windows: [WindowContext]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.frontmostApp = frontmostApp
        self.frameSize = frameSize
        self.scale = scale
        self.windows = windows
    }

    /// The first window in `windows` whose frame contains (rect.midX, rect.midY); nil if none.
    public func window(containing rect: PixelRect) -> WindowContext? {
        let mx = rect.midX
        let my = rect.midY
        return windows.first { $0.frame.contains(x: mx, y: my) }
    }

    /// Returns a copy with `title` cleared to `nil` on every entry in `windows`.
    func strippingWindowTitles() -> CaptureSession {
        var copy = self
        copy.windows = windows.map { window in
            var copy = window
            copy.title = nil
            return copy
        }
        return copy
    }
}
