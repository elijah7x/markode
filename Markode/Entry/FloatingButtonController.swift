import AppKit
import SwiftUI

private struct FloatingButtonContentView: View {
    let model: AppModel

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(.regularMaterial)
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                )
                .frame(width: 38, height: 38)
                .overlay {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .frame(width: 44, height: 44)

            if model.stagedCount > 0 {
                Text("\(model.stagedCount)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.red, in: Capsule())
                    .offset(x: -1, y: 1)
            }
        }
        .frame(width: 44, height: 44)
    }
}

private final class FloatingButtonHostView: NSView {
    private weak var model: AppModel?
    private var initialMouseScreen: NSPoint = .zero
    private var initialWindowOrigin: NSPoint = .zero
    private var didDrag = false

    init(frame: NSRect, model: AppModel) {
        self.model = model
        super.init(frame: frame)

        let hostingView = NSHostingView(rootView: FloatingButtonContentView(model: model))
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        initialMouseScreen = NSEvent.mouseLocation
        initialWindowOrigin = window?.frame.origin ?? .zero
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - initialMouseScreen.x
        let dy = current.y - initialMouseScreen.y
        if hypot(dx, dy) > 3 {
            didDrag = true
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
        let menu = NSMenu()

        let markItem = NSMenuItem(
            title: String(localized: "Mark Screen"),
            action: #selector(markScreen(_:)),
            keyEquivalent: ""
        )
        markItem.target = self
        menu.addItem(markItem)

        let trayItem = NSMenuItem(
            title: String(localized: "Open Tray"),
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
    private static let buttonSize = NSSize(width: 44, height: 44)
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
        panel?.orderOut(nil)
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
