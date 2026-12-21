import AppKit
import MarkodeCore
import SwiftUI

struct MainSidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedStatus: FragmentStatus
    let onStartCapture: () -> Void

    @State private var hasScreenRecording = ScreenRecordingPermission.isGranted
    @State private var isHoveringCapture = false
    @State private var isHoveringPermission = false
    @State private var isHoveringTivanoStatus = false
    @State private var hoveredStatus: FragmentStatus?

    var body: some View {
        VStack(spacing: 0) {
            WindowDragArea()
                .frame(height: 30)

            ZStack {
                if model.isShowingSettings {
                    settingsRail
                        .transition(.opacity)
                } else {
                    workspaceRail
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.14), value: model.isShowingSettings)
        }
        .frame(width: Theme.sidebarWidth)
        .task {
            hasScreenRecording = ScreenRecordingPermission.isGranted
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                hasScreenRecording = ScreenRecordingPermission.isGranted
            }
        }
        .onChange(of: model.isShowingSettings) { _, _ in
            hasScreenRecording = ScreenRecordingPermission.isGranted
        }
    }

    private var workspaceRail: some View {
        VStack(spacing: 0) {
            newCaptureButton
                .padding(.bottom, 12)

            VStack(spacing: 2) {
                workspaceNavRow(
                    status: .staged,
                    title: "Staged",
                    systemImage: "tray",
                    count: model.stagedCount,
                    usePillCount: true
                )

                workspaceNavRow(
                    status: .delivered,
                    title: "Delivered",
                    systemImage: "checkmark.circle",
                    count: model.deliveredCount,
                    usePillCount: false
                )
            }

            WindowDragArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !hasScreenRecording {
                permissionWarningRow
                    .padding(.bottom, 8)
            }

            quietFooter
                .padding(.bottom, 10)
        }
        .padding(.top, 16)
        .padding(.horizontal, 10)
    }

    private var settingsRail: some View {
        VStack(spacing: 0) {
            SettingsBackRow {
                withAnimation(.easeOut(duration: 0.14)) {
                    model.closeSettings()
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 16)

            SettingsPageList(
                selection: model.selectedSettingsTab,
                hasScreenRecording: hasScreenRecording,
                hasAvailableUpdate: model.hasAvailableUpdate
            ) { tab in
                model.selectedSettingsTab = tab
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            WindowDragArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 0) {
                SettingsHushwoodFooterButton(isSelected: model.selectedSettingsTab == .hushwood) {
                    model.selectedSettingsTab = .hushwood
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
    }

    private var newCaptureButton: some View {
        Button(action: onStartCapture) {
            HStack(spacing: 7) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                Text("New Capture")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if model.preferences.hotkeyEnabled {
                    Text(model.preferences.hotkey.displayString)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Theme.traySurface.opacity(0.8))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        )
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHoveringCapture && !model.isMarking ? Theme.controlHover : Theme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isMarking)
        .opacity(model.isMarking ? 0.5 : 1)
        .onHover { hovering in
            isHoveringCapture = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isHoveringCapture)
        .help(captureButtonHelp)
    }

    private func workspaceNavRow(
        status: FragmentStatus,
        title: LocalizedStringKey,
        systemImage: String,
        count: Int,
        usePillCount: Bool
    ) -> some View {
        let isSelected = selectedStatus == status
        let isHovering = hoveredStatus == status

        return Button {
            selectedStatus = status
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.inkPrimary : Theme.inkSecondary)
                    .frame(width: 16, alignment: .center)

                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.inkPrimary : Theme.inkSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if usePillCount {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(isSelected ? Theme.inkPrimary : Theme.inkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(isSelected ? Theme.traySurface : Theme.controlFill)
                        )
                } else {
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(isSelected ? Theme.inkSecondary : Theme.inkTertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                    .fill(
                        isSelected
                            ? Theme.controlActive
                            : (isHovering ? Theme.controlFill : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredStatus = status
            } else if hoveredStatus == status {
                hoveredStatus = nil
            }
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private var permissionWarningRow: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                model.openSettings(tab: .permissions)
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(Theme.statusWarning)
                    .frame(width: 6, height: 6)

                Text("Needs Screen Recording permission")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                    .fill(isHoveringPermission ? Theme.controlHover : Theme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHoveringPermission = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isHoveringPermission)
    }

    private var quietFooter: some View {
        VStack(spacing: 8) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, 2)

            HStack(spacing: 6) {
                Button {
                    guard !isTivanoReady else { return }
                    withAnimation(.easeOut(duration: 0.14)) {
                        model.openSettings(tab: .delivery)
                    }
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(Theme.tivanoDotColor(for: model.tivano))
                            .frame(width: 6, height: 6)

                        Text(Theme.tivanoStatusLabel(for: model.tivano))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                            .fill(isHoveringTivanoStatus && !isTivanoReady ? Theme.controlFill : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isTivanoReady)
                .onHover { hovering in
                    isHoveringTivanoStatus = hovering
                }
                .animation(.easeOut(duration: 0.12), value: isHoveringTivanoStatus)

                MarkodeIconButton(
                    systemName: "arrow.clockwise",
                    size: 26,
                    isActive: false,
                    help: String(localized: "Refresh Tivano status")
                ) {
                    Task {
                        await model.refreshTivano()
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private var isTivanoReady: Bool {
        if case .ready = model.tivano {
            return true
        }
        return false
    }

    private var captureButtonHelp: String {
        if model.preferences.hotkeyEnabled {
            String(localized: "New Capture (\(model.preferences.hotkey.displayString))")
        } else {
            String(localized: "New Capture")
        }
    }
}

private struct SettingsBackMark: Shape {
    let tipRadius: CGFloat
    let wingRadius: CGFloat
    let notchDepth: CGFloat
    let frontCurve: CGFloat

    init(
        tipRadius: CGFloat = 0.78,
        wingRadius: CGFloat = 0.85,
        notchDepth: CGFloat = 0.38,
        frontCurve: CGFloat = 0.04
    ) {
        self.tipRadius = tipRadius
        self.wingRadius = wingRadius
        self.notchDepth = notchDepth
        self.frontCurve = frontCurve
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let nose = CGPoint(x: rect.minX, y: rect.midY)
        let top = CGPoint(x: rect.maxX, y: rect.minY)
        let bottom = CGPoint(x: rect.maxX, y: rect.maxY)
        let notch = CGPoint(x: rect.maxX - w * notchDepth, y: rect.midY)

        func step(from a: CGPoint, toward b: CGPoint, dist: CGFloat) -> CGPoint {
            let dx = b.x - a.x
            let dy = b.y - a.y
            let len = hypot(dx, dy)
            guard len > 0 else { return a }
            let d = min(dist, len * 0.45)
            return CGPoint(x: a.x + dx / len * d, y: a.y + dy / len * d)
        }

        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }

        let n1 = step(from: nose, toward: top, dist: tipRadius * 1.45)
        let n2 = step(from: nose, toward: bottom, dist: tipRadius * 1.45)
        let t1 = step(from: top, toward: nose, dist: wingRadius * 1.3)
        let t2 = step(from: top, toward: notch, dist: wingRadius * 1.25)
        let b1 = step(from: bottom, toward: notch, dist: wingRadius * 1.25)
        let b2 = step(from: bottom, toward: nose, dist: wingRadius * 1.3)
        let k1 = step(from: notch, toward: top, dist: wingRadius * 1.4)
        let k2 = step(from: notch, toward: bottom, dist: wingRadius * 1.4)

        let topMid = mid(n1, t1)
        let topCtrl = CGPoint(
            x: topMid.x - h * frontCurve * 0.4,
            y: topMid.y - h * frontCurve
        )
        let botMid = mid(b2, n2)
        let botCtrl = CGPoint(
            x: botMid.x - h * frontCurve * 0.4,
            y: botMid.y + h * frontCurve
        )

        var path = Path()
        path.move(to: n1)
        path.addQuadCurve(to: t1, control: topCtrl)
        path.addQuadCurve(to: t2, control: top)
        path.addLine(to: k1)
        path.addQuadCurve(to: k2, control: notch)
        path.addLine(to: b1)
        path.addQuadCurve(to: b2, control: bottom)
        path.addQuadCurve(to: n2, control: botCtrl)
        path.addQuadCurve(to: n1, control: nose)
        path.closeSubpath()
        return path
    }
}

private struct SettingsBackRow: View {
    let action: () -> Void

    @State private var isHoveringBack = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    SettingsBackMark(
                        tipRadius: 0.78,
                        wingRadius: 0.85,
                        notchDepth: 0.38,
                        frontCurve: 0.04
                    )
                    .frame(width: 7.8, height: 9.0)
                    .padding(.leading, 7.5)
                    .offset(x: isHoveringBack ? -1.5 : 0)
                }
                .frame(width: 20, alignment: .leading)

                Text("Home")
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 4)
            }
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .foregroundStyle(isHoveringBack ? Theme.inkPrimary : Theme.inkSecondary)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                    .fill(isHoveringBack ? Theme.controlFill : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHoveringBack = hovering
        }
        .animation(.easeOut(duration: 0.1), value: isHoveringBack)
        .help(String(localized: "Back to Markode"))
        .accessibilityLabel(Text("Back to Markode"))
    }
}

private struct SettingsPageList: View {
    private static let rowHeight: CGFloat = 28
    private static let rowSpacing: CGFloat = 1
    private static let rowPitch: CGFloat = rowHeight + rowSpacing

    let selection: SettingsTab
    let hasScreenRecording: Bool
    let hasAvailableUpdate: Bool
    let onSelect: (SettingsTab) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredSettingsIndex: Int?

    private let tabs = SettingsTab.menuTabs

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                row(for: tab, at: index)
            }
        }
        .overlay(alignment: .topLeading) {
            tickScale
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let totalHeight = CGFloat(tabs.count) * Self.rowPitch - Self.rowSpacing
                guard !tabs.isEmpty, location.y >= 0, location.y <= totalHeight else {
                    if hoveredSettingsIndex != nil {
                        hoveredSettingsIndex = nil
                    }
                    return
                }
                let clamped = min(max(Int(floor(location.y / Self.rowPitch)), 0), tabs.count - 1)
                if hoveredSettingsIndex != clamped {
                    hoveredSettingsIndex = clamped
                }
            case .ended:
                if hoveredSettingsIndex != nil {
                    hoveredSettingsIndex = nil
                }
            }
        }
    }

    private func row(for tab: SettingsTab, at index: Int) -> some View {
        let isSelected = selection == tab
        let isHovered = hoveredSettingsIndex == index
        let distance = hoveredSettingsIndex.map { abs($0 - index) }
        let textScale: CGFloat = reduceMotion ? 1.0 : (distance == 0 ? 1.09 : (distance == 1 ? 1.035 : 1.0))
        let textOffsetX: CGFloat = reduceMotion ? 0 : (distance == 0 ? 4 : (distance == 1 ? 1.5 : 0))

        return Button {
            onSelect(tab)
        } label: {
            HStack(spacing: 8) {
                settingsTabTitle(for: tab)
                    .font(.system(size: 13.5, weight: isSelected || isHovered ? .medium : .regular))
                    .foregroundStyle(Theme.inkPrimary.opacity(isSelected || isHovered ? 1.0 : 0.86))
                    .lineLimit(1)
                    .scaleEffect(textScale, anchor: .leading)
                    .offset(x: textOffsetX)
                    .animation(.smooth(duration: 0.22), value: hoveredSettingsIndex)

                Spacer(minLength: 4)

                if tab == .permissions && !hasScreenRecording {
                    Circle()
                        .fill(Theme.statusWarning)
                        .frame(width: 6, height: 6)
                } else if tab == .about && hasAvailableUpdate {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(Text("Update available"))
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                    .fill(
                        isSelected
                            ? Theme.controlActive
                            : (isHovered ? Theme.controlFill : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: isHovered)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private var tickScale: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                let isSelected = selection == tab
                let isHovered = hoveredSettingsIndex == index
                let distance = hoveredSettingsIndex.map { abs($0 - index) }
                let majorWidth: CGFloat = isHovered ? 14 : (isSelected ? 11 : (distance == 1 ? 9 : 5.5))
                let majorFill: Color = (isSelected && !isHovered)
                    ? Theme.accent
                    : Theme.inkPrimary.opacity(isHovered ? 0.92 : (distance == 1 ? 0.50 : 0.26))

                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(majorFill)
                    .frame(width: majorWidth, height: 2)
                    .offset(y: CGFloat(index) * Self.rowPitch + 13)

                if index < tabs.count - 1 {
                    RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                        .fill(Theme.inkPrimary.opacity(0.16))
                        .frame(width: 3, height: 1.5)
                        .offset(y: CGFloat(index) * Self.rowPitch + Self.rowHeight + (Self.rowSpacing - 1.5) / 2)
                }
            }
        }
        .frame(width: 14, alignment: .topLeading)
        .padding(.leading, 2)
        .opacity(hoveredSettingsIndex == nil ? 0 : 1)
        .animation(reduceMotion ? .easeOut(duration: 0.14) : .smooth(duration: 0.22), value: hoveredSettingsIndex)
        .animation(.easeOut(duration: 0.14), value: selection)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func settingsTabTitle(for tab: SettingsTab) -> some View {
        switch tab {
        case .entry:
            Text("Entry")
        case .permissions:
            Text("Permissions")
        case .delivery:
            Text("Delivery")
        case .storage:
            Text("Storage")
        case .about:
            Text("About")
        case .hushwood:
            Text(verbatim: "hushwood")
        }
    }
}
