import AppKit
import CoreFoundation
import CoreGraphics
import Foundation
import Observation
import SwiftUI

private nonisolated func tccAccessChangedCallback(
    _ center: CFNotificationCenter?,
    _ observer: UnsafeMutableRawPointer?,
    _ name: CFNotificationName?,
    _ object: UnsafeRawPointer?,
    _ userInfo: CFDictionary?
) {
    Task { @MainActor in
        PermissionCompanionController.shared.refreshStatuses()
    }
}

private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@Observable
final class PermissionCompanionController {
    static let shared = PermissionCompanionController()

    private static let systemSettingsBundleID = "com.apple.systempreferences"
    private static let panelWidth: CGFloat = 360
    private static let dockingGap: CGFloat = 16
    private static let minimumSettingsWidth: CGFloat = 420
    private static let minimumSettingsHeight: CGFloat = 320

    var screenRecordingGranted: Bool
    var accessibilityGranted: Bool
    var isPresented: Bool = false
    var activeKind: MarkodePermissionKind = .screenRecording

    @ObservationIgnored private var panel: CompanionPanel?
    @ObservationIgnored private var hostingView: NSHostingView<PermissionCompanionCardView>?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var trackingTimer: Timer?
    @ObservationIgnored private var autoDismissTask: Task<Void, Never>?
    @ObservationIgnored private var followUpTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var hasPositionedFallback = false
    @ObservationIgnored private var seenSystemSettingsWindow = false
    @ObservationIgnored private var lastSettingsFrame: NSRect?
    @ObservationIgnored private var missingSettingsSince: ContinuousClock.Instant?

    var allGranted: Bool {
        screenRecordingGranted && accessibilityGranted
    }

    var grantedCount: Int {
        (screenRecordingGranted ? 1 : 0) + (accessibilityGranted ? 1 : 0)
    }

    private init() {
        self.screenRecordingGranted = ScreenRecordingPermission.isGranted
        self.accessibilityGranted = AccessibilityPermission.isGranted

        if let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter() {
            CFNotificationCenterAddObserver(
                darwinCenter,
                Unmanaged.passUnretained(self).toOpaque(),
                tccAccessChangedCallback,
                "com.apple.tcc.access.changed" as CFString,
                nil,
                .deliverImmediately
            )
        }
    }

    func isGranted(_ kind: MarkodePermissionKind) -> Bool {
        switch kind {
        case .screenRecording:
            screenRecordingGranted
        case .accessibility:
            accessibilityGranted
        }
    }

    func refreshStatuses() {
        let wasActiveGranted = isGranted(activeKind)
        let newScreenRecording = ScreenRecordingPermission.isGranted
        let newAccessibility = AccessibilityPermission.isGranted

        if screenRecordingGranted != newScreenRecording {
            screenRecordingGranted = newScreenRecording
        }
        if accessibilityGranted != newAccessibility {
            accessibilityGranted = newAccessibility
        }

        if isPresented, !wasActiveGranted, isGranted(activeKind) {
            scheduleAutoDismiss(for: activeKind)
        }
    }

    func requestPermission(_ kind: MarkodePermissionKind) {
        switch kind {
        case .screenRecording:
            _ = ScreenRecordingPermission.request()
            refreshStatuses()
            if !screenRecordingGranted {
                openCompanion(for: .screenRecording)
            }
        case .accessibility:
            _ = AccessibilityPermission.requestPrompt()
            refreshStatuses()
            if !accessibilityGranted {
                openCompanion(for: .accessibility)
            }
        }
    }

    func openSystemSettings(for kind: MarkodePermissionKind) {
        NSWorkspace.shared.open(kind.systemSettingsURL)
        activateSystemSettings()
    }

    func openCompanion(for kind: MarkodePermissionKind) {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        activeKind = kind
        isPresented = true
        seenSystemSettingsWindow = false
        lastSettingsFrame = nil
        missingSettingsSince = .now

        openSystemSettings(for: kind)

        let panel = ensurePanel()
        if !panel.isVisible {
            hasPositionedFallback = false
        }
        hostingView?.layoutSubtreeIfNeeded()
        updatePanelPlacement()
        panel.orderFrontRegardless()
        startTimers()
    }

    func dismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        cancelFollowUpChecks()
        stopTimers()
        isPresented = false
        hasPositionedFallback = false
        seenSystemSettingsWindow = false
        lastSettingsFrame = nil
        missingSettingsSince = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
        hostingView = nil
    }

    fileprivate func handleIconDragEnded() {
        NSApp.deactivate()
        activateSystemSettings()

        cancelFollowUpChecks()
        let delaysMs = [150, 500, 1_000]
        followUpTasks = delaysMs.map { delayMs in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled else { return }
                self?.refreshStatuses()
            }
        }
    }

    // MARK: - Private Helpers

    private func activateSystemSettings() {
        if let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: Self.systemSettingsBundleID
        ).first {
            app.activate()
        }
    }

    private func scheduleAutoDismiss(for kind: MarkodePermissionKind) {
        autoDismissTask?.cancel()
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            guard self.isPresented, self.activeKind == kind, self.isGranted(kind) else { return }
            self.dismiss()
            NSApp.activate()
        }
    }

    private func cancelFollowUpChecks() {
        for task in followUpTasks {
            task.cancel()
        }
        followUpTasks.removeAll()
    }

    private func ensurePanel() -> CompanionPanel {
        if let panel {
            return panel
        }

        let newPanel = CompanionPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.isExcludedFromWindowsMenu = true
        newPanel.isMovableByWindowBackground = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let hosting = NSHostingView(rootView: PermissionCompanionCardView(controller: self))
        hosting.sizingOptions = [.intrinsicContentSize]
        newPanel.contentView = hosting

        self.hostingView = hosting
        self.panel = newPanel
        return newPanel
    }

    private func startTimers() {
        if pollTimer == nil {
            let poll = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshStatuses()
                }
            }
            poll.tolerance = 0.08
            RunLoop.main.add(poll, forMode: .common)
            pollTimer = poll
        }

    }

    private func trackSettingsWindow(moving: Bool) {
        let interval = moving ? 1.0 / 30.0 : 1.0 / 5.0
        guard trackingTimer?.timeInterval != interval else { return }
        trackingTimer?.invalidate()
        let tracking = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePanelPlacement() }
        }
        tracking.tolerance = interval * 0.1
        RunLoop.main.add(tracking, forMode: .common)
        trackingTimer = tracking
    }

    private func stopTimers() {
        pollTimer?.invalidate()
        pollTimer = nil
        trackingTimer?.invalidate()
        trackingTimer = nil
    }

    private func updatePanelPlacement() {
        guard isPresented, let panel, let hostingView else { return }

        let fittingHeight = max(hostingView.fittingSize.height.rounded(.up), 1)
        let targetSize = NSSize(width: Self.panelWidth, height: fittingHeight)

        if abs(panel.frame.width - targetSize.width) > 0.5
            || abs(panel.frame.height - targetSize.height) > 0.5
        {
            let anchoredTop = panel.frame.maxY
            let resizedFrame = NSRect(
                x: panel.frame.origin.x,
                y: anchoredTop - targetSize.height,
                width: targetSize.width,
                height: targetSize.height
            )
            panel.setFrame(resizedFrame, display: true)
            panel.invalidateShadow()
        }

        if let settingsFrame = Self.locateSystemSettingsWindowFrame() {
            trackSettingsWindow(moving: lastSettingsFrame != nil && lastSettingsFrame != settingsFrame)
            lastSettingsFrame = settingsFrame
            seenSystemSettingsWindow = true
            missingSettingsSince = nil
            let targetOrigin = Self.dockedOrigin(for: panel.frame.size, beside: settingsFrame)
            if abs(panel.frame.origin.x - targetOrigin.x) > 0.5
                || abs(panel.frame.origin.y - targetOrigin.y) > 0.5
            {
                panel.setFrameOrigin(targetOrigin)
            }
            hasPositionedFallback = true
        } else {
            trackSettingsWindow(moving: false)
            lastSettingsFrame = nil
            let now = ContinuousClock.now
            let missingSince = missingSettingsSince ?? now
            missingSettingsSince = missingSince
            if missingSince.duration(to: now) >= .seconds(seenSystemSettingsWindow ? 2 : 30) {
                dismiss()
                return
            }
            if !hasPositionedFallback {
                panel.setFrameOrigin(Self.fallbackOrigin(for: panel.frame.size))
                hasPositionedFallback = true
            }
        }
    }

    // MARK: - Window Discovery & Docking

    private static func locateSystemSettingsWindowFrame() -> NSRect? {
        let settingsPIDs = Set(
            NSRunningApplication.runningApplications(
                withBundleIdentifier: systemSettingsBundleID
            ).map(\.processIdentifier)
        )

        guard let windowInfoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = primaryScreenHeight()

        for info in windowInfoList {
            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let ownerName = info[kCGWindowOwnerName as String] as? String
            let matchesOwner = (ownerPID.map { settingsPIDs.contains($0) } ?? false)
                || ownerName == "System Settings"
                || ownerName == "系统设置"
            guard matchesOwner else { continue }

            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer == 0 else {
                continue
            }

            guard let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  alpha > 0.05 else {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgRect.width >= minimumSettingsWidth,
                  cgRect.height >= minimumSettingsHeight else {
                continue
            }

            return NSRect(
                x: cgRect.origin.x,
                y: primaryHeight - cgRect.maxY,
                width: cgRect.width,
                height: cgRect.height
            )
        }

        return nil
    }

    private static func primaryScreenHeight() -> CGFloat {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
    }

    private static func screenContaining(_ rect: NSRect) -> NSScreen? {
        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0

        for screen in NSScreen.screens {
            let intersection = screen.frame.intersection(rect)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestScreen = screen
            }
        }

        if let bestScreen {
            return bestScreen
        }

        let center = NSPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    private static func dockedOrigin(
        for panelSize: NSSize,
        beside settingsFrame: NSRect
    ) -> NSPoint {
        let screen = screenContaining(settingsFrame) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap = dockingGap

        let rightX = settingsFrame.maxX + gap
        let leftX = settingsFrame.minX - gap - panelSize.width
        let maxValidX = max(visible.minX, visible.maxX - panelSize.width)

        let chosenX: CGFloat
        if rightX + panelSize.width <= visible.maxX {
            chosenX = rightX
        } else if leftX >= visible.minX {
            chosenX = leftX
        } else {
            let rightSpace = visible.maxX - settingsFrame.maxX
            let leftSpace = settingsFrame.minX - visible.minX
            let preferredX = rightSpace >= leftSpace ? rightX : leftX
            chosenX = min(max(preferredX, visible.minX), maxValidX)
        }

        let flushTopY = settingsFrame.maxY - panelSize.height
        let maxValidY = max(visible.minY, visible.maxY - panelSize.height)
        let chosenY = min(max(flushTopY, visible.minY), maxValidY)

        return NSPoint(x: chosenX.rounded(), y: chosenY.rounded())
    }

    private static func fallbackOrigin(for panelSize: NSSize) -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxValidX = max(visible.minX, visible.maxX - panelSize.width)
        let clampedX = min(max(visible.midX + 140, visible.minX), maxValidX)

        let maxValidY = max(visible.minY, visible.maxY - panelSize.height)
        let clampedY = min(max(visible.midY - panelSize.height / 2 + 40, visible.minY), maxValidY)

        return NSPoint(x: clampedX.rounded(), y: clampedY.rounded())
    }
}

// MARK: - Draggable App Icon Socket

private final class DraggableAppIconNSView: NSView, NSDraggingSource {
    var onHoverChanged: ((Bool) -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragEnded: (() -> Void)?

    private let imageView = NSImageView()
    private var hoverTrackingArea: NSTrackingArea?
    private var mouseDownEvent: NSEvent?
    private var isHovering = false
    private var isDragging = false

    override var intrinsicContentSize: NSSize {
        NSSize(width: 76, height: 76)
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureView() {
        wantsLayer = true

        imageView.image = NSApp.applicationIconImage
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.isEditable = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 60),
            imageView.heightAnchor.constraint(equalToConstant: 60),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Markode"))
        setAccessibilityHelp(
            String(localized: "Drag Markode into System Settings, or click + below the list.")
        )
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        onHoverChanged?(true)
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        onHoverChanged?(false)
        if !isDragging {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        isDragging = false
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let downEvent = mouseDownEvent else { return }

        let dx = event.locationInWindow.x - downEvent.locationInWindow.x
        let dy = event.locationInWindow.y - downEvent.locationInWindow.y
        guard hypot(dx, dy) >= 2 else { return }

        isDragging = true
        imageView.alphaValue = 0.42
        onDragStateChanged?(true)

        let bundleURL = Bundle.main.bundleURL as NSURL
        let draggingItem = NSDraggingItem(pasteboardWriter: bundleURL)

        let dragSize: CGFloat = 64
        let appIcon: NSImage? = NSApp.applicationIconImage
        let dragImage = (appIcon?.copy() as? NSImage)
            ?? NSImage(size: NSSize(width: dragSize, height: dragSize))
        dragImage.size = NSSize(width: dragSize, height: dragSize)

        let dragFrame = NSRect(
            x: (bounds.width - dragSize) / 2,
            y: (bounds.height - dragSize) / 2,
            width: dragSize,
            height: dragSize
        )
        draggingItem.setDraggingFrame(dragFrame, contents: dragImage)

        let session = beginDraggingSession(
            with: [draggingItem],
            event: downEvent,
            source: self
        )
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        if !isDragging {
            (isHovering ? NSCursor.openHand : NSCursor.arrow).set()
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            [.copy, .link, .generic]
        case .withinApplication:
            []
        @unknown default:
            .copy
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        isDragging = false
        mouseDownEvent = nil
        imageView.alphaValue = 1.0
        onDragStateChanged?(false)
        (isHovering ? NSCursor.openHand : NSCursor.arrow).set()
        onDragEnded?()
    }
}

private struct DraggableAppIconSocket: NSViewRepresentable {
    let onHoverChanged: (Bool) -> Void
    let onDragStateChanged: (Bool) -> Void
    let onDragEnded: () -> Void

    func makeNSView(context: Context) -> DraggableAppIconNSView {
        let view = DraggableAppIconNSView(frame: NSRect(x: 0, y: 0, width: 76, height: 76))
        view.onHoverChanged = onHoverChanged
        view.onDragStateChanged = onDragStateChanged
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: DraggableAppIconNSView, context: Context) {
        nsView.onHoverChanged = onHoverChanged
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onDragEnded = onDragEnded
    }
}

// MARK: - Companion Card View

struct PermissionCompanionCardView: View {
    let controller: PermissionCompanionController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var isHoveringIcon = false
    @State private var isDraggingIcon = false

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
    }

    private var socketShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
    }

    private var listShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
    }

    private var showsHighContrastBorders: Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }

    var body: some View {
        VStack(spacing: 16) {
            headerBar

            dragHeroSection

            permissionList

            if controller.activeKind == .screenRecording {
                Text("If capture still fails after granting access, quit and reopen Markode.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
        }
        .padding(16)
        .frame(width: 360)
        .background {
            if reduceTransparency {
                cardShape.fill(Theme.traySurface)
            } else {
                ZStack {
                    cardShape.fill(.regularMaterial)
                    cardShape.fill(Theme.traySurface.opacity(0.62))
                }
            }
        }
        .clipShape(cardShape)
        .overlay {
            cardShape
                .strokeBorder(Theme.hairlineStrong, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center) {
            CompanionCloseButton {
                controller.dismiss()
            }

            Spacer(minLength: 8)

            Text(verbatim: "\(controller.grantedCount) / 2")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
                .padding(.trailing, 2)
        }
    }

    private var dragHeroSection: some View {
        VStack(spacing: 12) {
            ZStack {
                socketShape
                    .fill(
                        isHoveringIcon && !isDraggingIcon
                            ? Theme.controlHover
                            : Theme.settingsTrayFill
                    )
                    .overlay {
                        socketShape
                            .strokeBorder(
                                isHoveringIcon ? Theme.hairlineStrong : Theme.hairline,
                                lineWidth: 0.5
                            )
                    }

                DraggableAppIconSocket(
                    onHoverChanged: { hovering in
                        isHoveringIcon = hovering
                    },
                    onDragStateChanged: { dragging in
                        isDraggingIcon = dragging
                    },
                    onDragEnded: {
                        controller.handleIconDragEnded()
                    }
                )
            }
            .frame(width: 76, height: 76)
            .scaleEffect(
                !reduceMotion && isHoveringIcon && !isDraggingIcon ? 1.03 : 1.0
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHoveringIcon)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isDraggingIcon)

            Text("Drag Markode into System Settings, or click + below the list.")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
        }
    }

    private var permissionList: some View {
        let kinds = MarkodePermissionKind.allCases

        return VStack(spacing: 0) {
            ForEach(Array(kinds.enumerated()), id: \.element.id) { index, kind in
                permissionRow(for: kind)

                if index < kinds.count - 1 {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 0.5)
                        .padding(.leading, 50)
                }
            }
        }
        .background(listShape.fill(Theme.settingsTrayFill))
        .clipShape(listShape)
        .overlay {
            if showsHighContrastBorders {
                listShape
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private func permissionRow(for kind: MarkodePermissionKind) -> some View {
        let granted = controller.isGranted(kind)
        let isActive = controller.activeKind == kind

        return HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive && !granted ? Theme.accentSoft : Theme.controlFill)

                Image(systemName: kind.systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isActive && !granted ? Theme.accent : Theme.inkSecondary)
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                Text(kind.rationale)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("Granted")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Theme.controlFill, in: Capsule(style: .continuous))
            } else {
                Button("Grant") {
                    controller.requestPermission(kind)
                }
                .markodePill(.compact, role: isActive ? .prominent : .neutral)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: granted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isActive)
    }
}

private struct CompanionCloseButton: View {
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isHovering ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(width: 24, height: 24)
                .background(
                    isHovering ? Theme.controlHover : Theme.controlFill,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Close"))
        .accessibilityLabel(Text("Close"))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
