import AppKit
import Observation
import SwiftUI

@Observable
private final class FloatingButtonInteraction {
    var isHovering: Bool = false
    var isPressed: Bool = false
}

private struct FloatingButtonContentView: View {
    let model: AppModel
    let interaction: FloatingButtonInteraction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(Theme.traySurface)
                .overlay(
                    Circle()
                        .fill(interaction.isHovering ? Theme.controlFill : Color.clear)
                )
                .overlay(
                    Circle()
                        .strokeBorder(Theme.hairlineStrong, lineWidth: 1)
                )
                .overlay {
                    SwallowIcon.SwallowMarkShape()
                        .fill(Theme.inkPrimary)
                        .frame(width: 18, height: 18)
                }
                .frame(width: 38, height: 38)
                .scaleEffect(reduceMotion ? 1 : (interaction.isPressed ? 0.93 : (interaction.isHovering ? 1.03 : 1.0)))
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: interaction.isHovering)
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: interaction.isPressed)
                .frame(width: 48, height: 48)

            if model.stagedCount > 0 {
                Text("\(model.stagedCount)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Theme.accent, in: Capsule())
                    .offset(x: -1, y: 1)
            }
        }
        .frame(width: 48, height: 48)
    }
}

private final class FloatingButtonHostView: NSView {
    private weak var model: AppModel?
    private let interaction = FloatingButtonInteraction()
    private var hoverTrackingArea: NSTrackingArea?
    private var initialMouseScreen: NSPoint = .zero
    private var initialWindowOrigin: NSPoint = .zero
    private var didDrag = false

    init(frame: NSRect, model: AppModel) {
        self.model = model
        super.init(frame: frame)

        let hostingView = NSHostingView(
            rootView: FloatingButtonContentView(model: model, interaction: interaction)
        )
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: "New Capture"))
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetInteraction() {
        interaction.isHovering = false
        interaction.isPressed = false
    }

    override func accessibilityPerformPress() -> Bool {
        guard let model, !model.isMarking else { return false }
        model.startMarking()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseEntered(with event: NSEvent) {
        interaction.isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        interaction.isHovering = false
    }

    override func mouseDown(with event: NSEvent) {
        initialMouseScreen = NSEvent.mouseLocation
        initialWindowOrigin = window?.frame.origin ?? .zero
        didDrag = false
        interaction.isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - initialMouseScreen.x
        let dy = current.y - initialMouseScreen.y
        if hypot(dx, dy) > 3 {
            didDrag = true
            interaction.isPressed = false
        }
        if didDrag {
            window?.setFrameOrigin(
                NSPoint(
                    x: initialWindowOrigin.x + dx,
                    y: initialWindowOrigin.y + dy
                )
            )
        }
    }

    override func mouseUp(with event: NSEvent) {
        interaction.isPressed = false
        let localPoint = convert(event.locationInWindow, from: nil)
        interaction.isHovering = bounds.contains(localPoint)

        if didDrag {
            if let origin = window?.frame.origin {
                model?.preferences.floatingButtonOrigin = origin
            }
        } else {
            model?.startMarking()
        }
        didDrag = false
    }

    override func rightMouseDown(with event: NSEvent) {
        interaction.isPressed = false
        let menu = NSMenu()

        let title: String
        if let model, model.preferences.hotkeyEnabled, !model.hotkeyRegistrationFailed {
            title = model.preferences.hotkey.newCaptureTitle
        } else {
            title = String(localized: "New Capture")
        }
        let markItem = NSMenuItem(
            title: title,
            action: #selector(markScreen(_:)),
            keyEquivalent: ""
        )
        markItem.target = self
        menu.addItem(markItem)

        let trayItem = NSMenuItem(
            title: String(localized: "Open Markode"),
            action: #selector(openTray(_:)),
            keyEquivalent: ""
        )
        trayItem.target = self
        menu.addItem(trayItem)

        menu.addItem(.separator())

        let hideItem = NSMenuItem(
            title: String(localized: "Hide Floating Button"),
            action: #selector(hideFloatingButton(_:)),
            keyEquivalent: ""
        )
        hideItem.target = self
        menu.addItem(hideItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func markScreen(_ sender: Any?) {
        model?.startMarking()
    }

    @objc private func openTray(_ sender: Any?) {
        model?.openTray()
    }

    @objc private func hideFloatingButton(_ sender: Any?) {
        guard let model else { return }
        model.preferences.floatingButtonEnabled = false
        model.applyEntryPreferences()
    }
}

final class FloatingButtonController {
    private static let buttonSize = NSSize(width: 48, height: 48)
    private static let defaultInset: CGFloat = 24

    private weak var model: AppModel?
    private var panel: NSPanel?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let panel = ensurePanel()
        panel.setFrameOrigin(resolvedOrigin())
        panel.orderFrontRegardless()
    }

    func hide() {
        if let hostView = panel?.contentView as? FloatingButtonHostView {
            hostView.resetInteraction()
        }
        panel?.orderOut(nil)
        if model?.preferences.floatingButtonEnabled != true {
            panel?.contentView = nil
            panel?.close()
            panel = nil
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }
        let origin = resolvedOrigin()
        let rect = NSRect(origin: origin, size: Self.buttonSize)
        let newPanel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.isMovableByWindowBackground = false

        if let model {
            newPanel.contentView = FloatingButtonHostView(
                frame: NSRect(origin: .zero, size: Self.buttonSize),
                model: model
            )
        }
        self.panel = newPanel
        return newPanel
    }

    private func resolvedOrigin() -> CGPoint {
        if let saved = model?.preferences.floatingButtonOrigin {
            let candidateRect = NSRect(origin: saved, size: Self.buttonSize)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(candidateRect) }) {
                return saved
            }
        }
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return CGPoint(
            x: visible.maxX - Self.buttonSize.width - Self.defaultInset,
            y: visible.minY + Self.defaultInset
        )
    }
}
