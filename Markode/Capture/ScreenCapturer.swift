import AppKit
import CoreGraphics
import MarkodeCore
import ScreenCaptureKit

actor PNGCache {
    private var image: SendableImage?
    private var task: Task<Data, Error>?

    init(image: SendableImage) {
        self.image = image
    }

    func data() async throws -> Data {
        if let existingTask = task {
            return try await existingTask.value
        }
        guard let image else {
            throw CaptureError.captureFailed(String(localized: "Couldn't encode the captured screen image."))
        }
        let encodingTask = Task.detached(priority: .utility) {
            try Self.encode(image)
        }
        self.task = encodingTask
        self.image = nil
        return try await encodingTask.value
    }

    private nonisolated static func encode(_ image: SendableImage) throws -> Data {
        guard let data = ImageRendering.pngData(image.cgImage) else {
            throw CaptureError.captureFailed(String(localized: "Couldn't encode the captured screen image."))
        }
        return data
    }
}

nonisolated struct FrozenFrame: Sendable {
    let image: SendableImage
    let session: CaptureSession
    let screenFrame: CGRect
    let displayID: CGDirectDisplayID
    let pngCache: PNGCache

    func framePNG() async throws -> Data {
        try await pngCache.data()
    }

    func replacingImage(_ newImage: SendableImage) -> FrozenFrame {
        FrozenFrame(
            image: newImage,
            session: session,
            screenFrame: screenFrame,
            displayID: displayID,
            pngCache: PNGCache(image: newImage)
        )
    }
}

nonisolated enum CaptureError: LocalizedError, Sendable {
    case noDisplay
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .noDisplay:
            String(localized: "Couldn't find the display under the pointer.")
        case .captureFailed(let detail):
            detail
        }
    }
}

enum ScreenCapturer {
    static func freezeDisplayUnderMouse() async throws -> FrozenFrame {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { screen in
            NSMouseInRect(mouseLocation, screen.frame, false)
        }) ?? NSScreen.screens.first(where: { screen in
            screen.frame.insetBy(dx: -1, dy: -1).contains(mouseLocation)
        }) ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen,
              let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw CaptureError.noDisplay
        }

        let displayID = CGDirectDisplayID(screenNumber.uint32Value)
        let screenFrame = screen.frame
        let initialScale = Double(screen.backingScaleFactor)
        guard screenFrame.width > 0, screenFrame.height > 0, initialScale > 0 else {
            throw CaptureError.noDisplay
        }

        let frontmost = WindowSnapshot.frontmostApp()

        let targetWidth = max(1, Int((screenFrame.width * CGFloat(initialScale)).rounded()))
        let targetHeight = max(1, Int((screenFrame.height * CGFloat(initialScale)).rounded()))
        let ourPID = ProcessInfo.processInfo.processIdentifier

        let windowsTask = Task.detached(priority: .userInitiated) {
            WindowSnapshot.windows(on: displayID, scale: initialScale)
        }
        let captureTask = Task.detached(priority: .userInitiated) {
            try await Self.captureDisplay(
                displayID: displayID,
                width: targetWidth,
                height: targetHeight,
                excludingPID: ourPID
            )
        }

        let capturedImage: SendableImage
        do {
            capturedImage = try await captureTask.value
        } catch {
            windowsTask.cancel()
            throw error
        }
        var windows = await windowsTask.value

        let imageWidth = capturedImage.cgImage.width
        let imageHeight = capturedImage.cgImage.height
        let computedScale = Double(imageWidth) / Double(screenFrame.width)

        if abs(computedScale - initialScale) > 0.001 {
            let ratio = computedScale / initialScale
            windows = windows.map { window in
                let rect = window.frame.cgRect
                let rescaled = PixelRect(
                    CGRect(
                        x: rect.origin.x * ratio,
                        y: rect.origin.y * ratio,
                        width: rect.size.width * ratio,
                        height: rect.size.height * ratio
                    )
                )
                return WindowContext(
                    windowID: window.windowID,
                    appName: window.appName,
                    bundleID: window.bundleID,
                    title: window.title,
                    frame: rescaled
                )
            }
        }

        let session = CaptureSession(
            frontmostApp: frontmost,
            frameSize: PixelSize(width: imageWidth, height: imageHeight),
            scale: computedScale,
            windows: windows
        )
        let pngCache = PNGCache(image: capturedImage)

        return FrozenFrame(
            image: capturedImage,
            session: session,
            screenFrame: screenFrame,
            displayID: displayID,
            pngCache: pngCache
        )
    }

    private nonisolated static func captureDisplay(
        displayID: CGDirectDisplayID,
        width: Int,
        height: Int,
        excludingPID: pid_t
    ) async throws -> SendableImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.captureFailed(error.localizedDescription)
        }

        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.noDisplay
        }

        let excludedApps = content.applications.filter { $0.processID == excludingPID }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.showsCursor = false
        config.captureResolution = .best

        do {
            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            return SendableImage(cgImage: cgImage)
        } catch {
            throw CaptureError.captureFailed(error.localizedDescription)
        }
    }
}
