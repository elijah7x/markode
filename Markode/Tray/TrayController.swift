import AppKit
import Observation
import SwiftUI

private final class MarkodeWindow: NSWindow {
    weak var model: AppModel?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           attachedSheet == nil,
           !(firstResponder is NSText)
        {
            if model?.pendingDelivery != nil {
                if model?.isSending == false {
                    withAnimation(.easeOut(duration: 0.14)) {
                        model?.cancelPendingDelivery()
                    }
                }
                return
            } else if model?.isShowingHushwood == true {
                withAnimation(.easeOut(duration: 0.14)) {
                    model?.isShowingHushwood = false
                }
                return
            } else if model?.isShowingSettings == true {
                withAnimation(.easeOut(duration: 0.14)) {
                    model?.closeSettings()
                }
                return
            }
        }
        super.sendEvent(event)
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        positionTrafficLights()
    }

    func positionTrafficLights() {
        guard !styleMask.contains(.fullScreen) else { return }

        let targets: [(NSWindow.ButtonType, CGFloat)] = [
            (.closeButton, 18),
            (.miniaturizeButton, 38),
            (.zoomButton, 58),
        ]
        let targetCenterYInWindow = frame.height - 26

        for (type, targetX) in targets {
            guard let button = standardWindowButton(type),
                  let superview = button.superview else {
                continue
            }
            let centerInSuperview = superview.convert(
                NSPoint(
                    x: targetX + button.frame.width / 2,
                    y: targetCenterYInWindow
                ),
                from: nil
            )
            let origin = NSPoint(
                x: (centerInSuperview.x - button.frame.width / 2).rounded(),
                y: (centerInSuperview.y - button.frame.height / 2).rounded()
            )
            if abs(button.frame.origin.x - origin.x) > 0.5 || abs(button.frame.origin.y - origin.y) > 0.5 {
                button.setFrameOrigin(origin)
            }
        }
    }
}

final class TrayController: NSObject, NSWindowDelegate {
    static weak var shared: TrayController?

    private static let frameAutosaveName = "MarkodeMain"

    private weak var model: AppModel?
    private var window: MarkodeWindow?
    private var isReopening = false
    private var hidWindowForCapture = false
    private var isStartingCapture = false

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    init(model: AppModel) {
        self.model = model
        super.init()
        Self.shared = self
    }

    func show() {
        hidWindowForCapture = false
        let window = ensureWindow()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.positionTrafficLights()
        Task { @MainActor [weak window] in
            window?.positionTrafficLights()
        }
        bringToFrontIfDeclined()
        Task {
            await model?.refreshTargets()
        }
    }

    /// macOS may decline `activate()` while another app is in front, as after a failed paste.
    /// Reopening the running app through Launch Services does bring it forward.
    private func bringToFrontIfDeclined() {
        guard !NSApp.isActive, !isReopening else { return }
        isReopening = true
        Task {
            defer { isReopening = false }
            try? await Task.sleep(for: .milliseconds(200))
            guard !NSApp.isActive else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
    }

    func startCapture() {
        guard let model, !model.isMarking, !isStartingCapture else { return }

        let wasVisible = window?.isVisible == true
        guard wasVisible else {
            hidWindowForCapture = false
            model.startMarking()
            return
        }

        hidWindowForCapture = true
        window?.orderOut(nil)

        isStartingCapture = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(35))
            guard let self else { return }
            self.isStartingCapture = false
            guard let model = self.model else {
                self.hidWindowForCapture = false
                return
            }

            model.startMarking()
            if model.isMarking {
                self.observeMarking()
            } else if self.hidWindowForCapture {
                self.hidWindowForCapture = false
                self.window?.orderBack(nil)
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? MarkodeWindow,
              closingWindow === window else {
            return
        }
        hidWindowForCapture = false
        model?.closeSettings()
        model?.cancelPendingDelivery()
        closingWindow.saveFrame(usingName: Self.frameAutosaveName)
        closingWindow.setFrameAutosaveName("")
        closingWindow.delegate = nil
        closingWindow.model = nil
        closingWindow.contentViewController = nil
        window = nil
    }

    func windowDidResize(_ notification: Notification) {
        guard (notification.object as? MarkodeWindow) === window else { return }
        window?.positionTrafficLights()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard (notification.object as? MarkodeWindow) === window else { return }
        window?.positionTrafficLights()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard (notification.object as? MarkodeWindow) === window else { return }
        window?.positionTrafficLights()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? MarkodeWindow) === window else { return }
        window?.positionTrafficLights()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? MarkodeWindow) === window else { return }
        window?.positionTrafficLights()
    }

    private func observeMarking() {
        guard let model else {
            hidWindowForCapture = false
            return
        }
        guard model.isMarking else {
            if hidWindowForCapture {
                hidWindowForCapture = false
                show()
            }
            return
        }

        withObservationTracking {
            _ = model.isMarking
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeMarking()
            }
        }
    }

    private func ensureWindow() -> MarkodeWindow {
        if let window {
            return window
        }

        let newWindow = MarkodeWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.model = model
        newWindow.delegate = self
        newWindow.title = String(localized: "Markode")
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = true
        newWindow.titlebarSeparatorStyle = .none
        newWindow.tabbingMode = .disallowed
        newWindow.backgroundColor = Self.makeCanvasBackgroundColor()
        newWindow.isReleasedWhenClosed = false
        newWindow.isExcludedFromWindowsMenu = true
        newWindow.minSize = NSSize(width: 640, height: 460)

        let toolbar = NSToolbar(identifier: "MarkodeMainToolbar")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        newWindow.toolbar = toolbar
        newWindow.toolbarStyle = .unified

        if let model {
            let rootView = MainView(onStartCapture: { [weak self] in
                self?.startCapture()
            })
            .environment(model)
            let hostingController = NSHostingController(rootView: rootView)
            hostingController.safeAreaRegions = []
            newWindow.contentViewController = hostingController
        }

        newWindow.setContentSize(NSSize(width: 1000, height: 660))
        newWindow.minSize = NSSize(width: 640, height: 460)
        if !newWindow.setFrameUsingName(Self.frameAutosaveName) {
            newWindow.center()
        }
        newWindow.setFrameAutosaveName(Self.frameAutosaveName)
        newWindow.positionTrafficLights()

        self.window = newWindow
        return newWindow
    }

    private nonisolated static func makeCanvasBackgroundColor() -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 0x14 / 255.0, green: 0x15 / 255.0, blue: 0x19 / 255.0, alpha: 1)
                : NSColor(srgbRed: 0xF7 / 255.0, green: 0xF7 / 255.0, blue: 0xF8 / 255.0, alpha: 1)
        }
    }
}
