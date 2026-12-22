import AppKit
import MarkodeCore
import SwiftUI

// MARK: - App Icon Cache & View

private enum TargetAppIconCache {
    private static let tivanoBundleIDs = [
        "dev.tivano.Tivano",
        "dev.tivano.Tivano.preview",
        "dev.tivano.Tivano.dev",
    ]

    private static var iconsByBundleID: [String: NSImage] = [:]

    static func tivanoIcon() -> NSImage? {
        for bundleID in tivanoBundleIDs {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
               let icon = running.icon {
                iconsByBundleID[bundleID] = icon
                return icon
            }
        }
        for bundleID in tivanoBundleIDs {
            if let cached = iconsByBundleID[bundleID] {
                return cached
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                iconsByBundleID[bundleID] = icon
                return icon
            }
        }
        return nil
    }

    static func applicationIcon(bundleID: String) -> NSImage? {
        if let cached = iconsByBundleID[bundleID] {
            return cached
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let icon = running.icon {
            iconsByBundleID[bundleID] = icon
            return icon
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            iconsByBundleID[bundleID] = icon
            return icon
        }
        return nil
    }
}

struct TargetAppIconView: View {
    let target: DeliveryTarget
    let size: CGFloat

    var body: some View {
        switch target {
        case .tivano:
            if let icon = TargetAppIconCache.tivanoIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            } else {
                SwallowIcon.SwallowMarkShape()
                    .fill(Theme.inkPrimary)
                    .padding(size * 0.08)
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            }

        case .application(let bundleID, _, let pasteMode):
            if let icon = TargetAppIconCache.applicationIcon(bundleID: bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: max(3.5, size * 0.24), style: .continuous)
                        .fill(Theme.controlFill)
                        .overlay {
                            RoundedRectangle(cornerRadius: max(3.5, size * 0.24), style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        }

                    Image(systemName: pasteMode == .terminalText ? "terminal.fill" : "app.fill")
                        .font(.system(size: max(8, size * 0.52), weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                }
                .frame(width: size, height: size)
                .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Top-Bar Compound Split Button

struct DeliverySplitButton: View {
    @Environment(AppModel.self) private var model

    let selectedCount: Int
    let isDisabled: Bool
    let onSend: () -> Void

    @State private var isPopoverPresented = false

    private var selectedTarget: DeliveryTarget {
        model.preferences.selectedDeliveryTarget
    }

    private var showsTivanoNotReadyDot: Bool {
        guard selectedTarget.isTivano else { return false }
        switch model.tivano {
        case .notRunning, .unsupported:
            return true
        case .unknown, .ready:
            return false
        }
    }

    private var isSelectorDisabled: Bool {
        model.isSending || model.isShowingSettings || model.isShowingHushwood || model.pendingDelivery != nil
    }

    private var selectorHelpText: String {
        if selectedTarget.isTivano {
            return Theme.tivanoStatusLabel(for: model.tivano)
        }
        return String(localized: "Delivery target: \(selectedTarget.displayName)")
    }

    var body: some View {
        HStack(spacing: 1.5) {
            Button {
                let next = !isPopoverPresented
                isPopoverPresented = next
                if next {
                    Task {
                        await model.refreshTargets()
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    TargetAppIconView(target: selectedTarget, size: 14)

                    if showsTivanoNotReadyDot {
                        Circle()
                            .fill(Theme.statusWarning)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                    }

                    MaxWidthClampLayout(maxWidth: 112) {
                        Text(selectedTarget.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.leading, 1)
                }
            }
            .buttonStyle(
                SplitSegmentButtonStyle(
                    segment: .leading,
                    role: .neutral,
                    isActive: isPopoverPresented
                )
            )
            .disabled(isSelectorDisabled)
            .help(selectorHelpText)
            .accessibilityLabel(Text("Delivery target: \(selectedTarget.displayName)"))
            .anchoredPopover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
                DeliveryTargetPopoverContent(
                    model: model,
                    onDismiss: { isPopoverPresented = false }
                )
                .environment(model)
            }

            Button(action: onSend) {
                HStack(spacing: 6) {
                    if model.isSending {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }

                    Text("Send (\(selectedCount))")
                        .monospacedDigit()
                }
            }
            .buttonStyle(
                SplitSegmentButtonStyle(
                    segment: .trailing,
                    role: .prominent,
                    isActive: false
                )
            )
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(isDisabled)
            .help(String(localized: "Send to \(selectedTarget.displayName)"))
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private enum SplitSegmentSide {
    case leading
    case trailing

    var shape: UnevenRoundedRectangle {
        switch self {
        case .leading:
            UnevenRoundedRectangle(
                topLeadingRadius: 14,
                bottomLeadingRadius: 14,
                bottomTrailingRadius: 4,
                topTrailingRadius: 4,
                style: .continuous
            )
        case .trailing:
            UnevenRoundedRectangle(
                topLeadingRadius: 4,
                bottomLeadingRadius: 4,
                bottomTrailingRadius: 14,
                topTrailingRadius: 14,
                style: .continuous
            )
        }
    }

    var leadingPadding: CGFloat {
        switch self {
        case .leading: 9
        case .trailing: 10
        }
    }

    var trailingPadding: CGFloat {
        switch self {
        case .leading: 8
        case .trailing: 12
        }
    }
}

private struct SplitSegmentButtonStyle: ButtonStyle {
    let segment: SplitSegmentSide
    let role: PillControlRole
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(
            configuration: configuration,
            segment: segment,
            role: role,
            isActive: isActive
        )
    }

    private struct SegmentBody: View {
        let configuration: Configuration
        let segment: SplitSegmentSide
        let role: PillControlRole
        let isActive: Bool

        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var activeHover: Bool {
            isHovering && isEnabled
        }

        private var activePress: Bool {
            configuration.isPressed && isEnabled
        }

        private var backgroundColor: Color {
            switch role {
            case .neutral:
                if activePress || isActive {
                    Theme.controlActive
                } else if activeHover {
                    Theme.controlHover
                } else {
                    Theme.controlFill
                }
            case .prominent:
                (activePress || activeHover) ? Theme.accentHover : Theme.accent
            case .destructiveOnHover:
                activeHover ? Theme.dangerSoft : Theme.controlFill
            case .dangerConfirm:
                Theme.danger
            }
        }

        private var foregroundColor: Color {
            switch role {
            case .neutral, .destructiveOnHover:
                Theme.inkPrimary
            case .prominent:
                Theme.onAccent
            case .dangerConfirm:
                .white
            }
        }

        private var borderColor: Color? {
            switch role {
            case .neutral, .destructiveOnHover:
                Theme.hairline
            case .prominent, .dangerConfirm:
                nil
            }
        }

        var body: some View {
            let shape = segment.shape

            configuration.label
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(foregroundColor)
                .padding(.leading, segment.leadingPadding)
                .padding(.trailing, segment.trailingPadding)
                .frame(height: 28)
                .background(backgroundColor, in: shape)
                .overlay {
                    if let borderColor {
                        shape
                            .strokeBorder(borderColor, lineWidth: 0.5)
                    }
                }
                .contentShape(shape)
                .scaleEffect(activePress && !reduceMotion ? 0.98 : 1.0)
                .opacity(isEnabled ? 1.0 : 0.42)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovering in
                    isHovering = hovering
                }
        }
    }
}

nonisolated private struct MaxWidthClampLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let limit = min(proposal.width ?? maxWidth, maxWidth)
        let size = child.sizeThatFits(ProposedViewSize(width: limit, height: proposal.height))
        return CGSize(width: min(size.width, limit), height: size.height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let child = subviews.first else { return }
        child.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

// MARK: - Target Selector Popover

struct DeliveryTargetPopoverContent: View {
    let model: AppModel
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOtherAppsExpanded = false
    @State private var isHoveringOtherHeader = false

    private var selectedTarget: DeliveryTarget {
        model.preferences.selectedDeliveryTarget
    }

    private var tivanoDiscovered: DiscoveredTarget? {
        model.discoveredTargets.first(where: { $0.target.isTivano })
    }

    private var runningAgents: [DiscoveredTarget] {
        model.discoveredTargets.filter { $0.isKnownAgent && !$0.target.isTivano && $0.isRunning }
    }

    private var otherRunningApps: [DiscoveredTarget] {
        model.discoveredTargets.filter { !$0.isKnownAgent && !$0.target.isTivano && $0.isRunning }
    }

    private var tivanoSubtitle: String {
        if case .ready = model.tivano,
           let title = DeliveryStringHelpers.nonEmpty(tivanoDiscovered?.windowTitle),
           title != DeliveryTarget.tivano.displayName {
            return title
        }
        return Theme.tivanoStatusLabel(for: model.tivano)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            popoverList(scrollProxy: nil)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    popoverList(scrollProxy: proxy)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func popoverList(scrollProxy: ScrollViewProxy?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let tivanoTarget = tivanoDiscovered?.target ?? .tivano
            TargetPopoverRow(
                target: tivanoTarget,
                title: tivanoTarget.displayName,
                subtitle: tivanoSubtitle,
                badge: .direct,
                isSelected: selectedTarget.isTivano
            ) {
                select(tivanoTarget)
            }

            if !runningAgents.isEmpty {
                Text("Running Agents")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(.horizontal, 8)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(runningAgents) { item in
                        TargetPopoverRow(
                            target: item.target,
                            title: item.target.displayName,
                            subtitle: DeliveryStringHelpers.distinctSubtitle(
                                item.windowTitle,
                                from: item.target.displayName
                            ),
                            badge: Self.badge(for: item.target),
                            isSelected: selectedTarget.id == item.target.id
                        ) {
                            select(item.target)
                        }
                    }
                }
            }

            if !otherRunningApps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 0.5)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)

                    otherAppsDisclosureButton(scrollProxy: scrollProxy)
                        .id("otherRunningAppsHeader")

                    if isOtherAppsExpanded {
                        ForEach(otherRunningApps) { item in
                            TargetPopoverRow(
                                target: item.target,
                                title: item.target.displayName,
                                subtitle: DeliveryStringHelpers.distinctSubtitle(
                                    item.windowTitle,
                                    from: item.target.displayName
                                ),
                                badge: Self.badge(for: item.target),
                                isSelected: selectedTarget.id == item.target.id
                            ) {
                                select(item.target)
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 304, alignment: .leading)
    }

    private func otherAppsDisclosureButton(scrollProxy: ScrollViewProxy?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return Button {
            let expanding = !isOtherAppsExpanded
            if reduceMotion {
                isOtherAppsExpanded = expanding
            } else {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isOtherAppsExpanded = expanding
                }
            }
            if expanding, let scrollProxy {
                Task { @MainActor in
                    if reduceMotion {
                        scrollProxy.scrollTo("otherRunningAppsHeader", anchor: .top)
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            scrollProxy.scrollTo("otherRunningAppsHeader", anchor: .top)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("Other running apps")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHoveringOtherHeader ? Theme.inkPrimary : Theme.inkSecondary)

                Text("\(otherRunningApps.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.inkTertiary)

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHoveringOtherHeader ? Theme.inkPrimary : Theme.inkTertiary)
                    .rotationEffect(.degrees(isOtherAppsExpanded ? 90 : 0))
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if isHoveringOtherHeader {
                    shape.fill(Theme.controlHover)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHoveringOtherHeader = hovering
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHoveringOtherHeader)
        .accessibilityValue(isOtherAppsExpanded ? Text("Expanded") : Text("Collapsed"))
    }

    private func select(_ target: DeliveryTarget) {
        model.selectDeliveryTarget(target)
        onDismiss()
    }

    private static func badge(for target: DeliveryTarget) -> TargetRowBadge? {
        if case .application(_, _, .terminalText) = target {
            return .terminal
        }
        return nil
    }
}

private enum TargetRowBadge {
    case direct
    case terminal
}

private struct TargetPopoverRow: View {
    let target: DeliveryTarget
    let title: String
    let subtitle: String?
    let badge: TargetRowBadge?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                TargetAppIconView(target: target, size: 20)

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let badge {
                            badgeView(badge)
                                .fixedSize()
                        }
                    }

                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, subtitle == nil ? 7 : 6)
            .frame(minHeight: 36)
            .background {
                if isHovering {
                    shape.fill(Theme.controlHover)
                } else if isSelected {
                    shape.fill(Theme.controlFill.opacity(0.65))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovering)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    @ViewBuilder
    private func badgeView(_ badge: TargetRowBadge) -> some View {
        switch badge {
        case .direct:
            Text("Direct")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Theme.accentSoft, in: Capsule(style: .continuous))
        case .terminal:
            Text("Terminal")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Theme.controlFill, in: Capsule(style: .continuous))
        }
    }
}

// MARK: - Jing-Style In-Window Confirm Delivery Sheet

struct ConfirmDeliverySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let pending: PendingDelivery

    private var targetName: String {
        if let context = pending.context,
           let resolved = DeliveryStringHelpers.nonEmpty(context.resolvedAppName) {
            return resolved
        }
        return pending.target.displayName
    }

    private var isTargetRunning: Bool {
        pending.context?.isRunning == true
    }

    private var canConfirmDelivery: Bool {
        !pending.isInspecting && pending.context != nil && isTargetRunning && !model.isSending
    }

    private var needsAccessibilityPermission: Bool {
        pending.target.requiresAccessibility
            && !model.permissions.accessibilityGranted
            && isTargetRunning
    }

    private var summaryText: String {
        let marksPart = pending.itemCount == 1
            ? String(localized: "1 mark")
            : String(localized: "\(pending.itemCount) marks")
        guard pending.estimatedImageCount > 0 else {
            return marksPart
        }
        let imagesPart = pending.estimatedImageCount == 1
            ? String(localized: "1 image")
            : String(localized: "\(pending.estimatedImageCount) images")
        return "\(marksPart) · \(imagesPart)"
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(
                    reduceTransparency
                        ? Theme.canvas.opacity(0.88)
                        : Color.black.opacity(scheme == .dark ? 0.42 : 0.24)
                )
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if !model.isSending {
                        model.cancelPendingDelivery()
                    }
                }

            cardContent
                .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var cardContent: some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return VStack(alignment: .leading, spacing: 14) {
            headerRow

            contextTray

            Text(summaryText)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)

            if needsAccessibilityPermission {
                accessibilityNoticeBox
            }

            bottomActionBar
                .padding(.top, 2)
        }
        .padding(24)
        .frame(width: 424)
        .background {
            ZStack {
                if reduceTransparency {
                    cardShape.fill(Theme.traySurface)
                } else {
                    cardShape.fill(.regularMaterial)
                    cardShape.fill(Theme.traySurface.opacity(scheme == .dark ? 0.36 : 0.52))
                }
            }
            .overlay {
                cardShape.strokeBorder(Theme.hairlineStrong, lineWidth: 0.5)
            }
        }
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.36 : 0.11),
            radius: 28,
            y: 10
        )
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            TargetAppIconView(target: pending.target, size: 32)

            Text("Send to \(pending.target.displayName)")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            MarkodeIconButton(
                systemName: "arrow.clockwise",
                size: 26,
                isActive: false,
                help: String(localized: "Refresh target window")
            ) {
                model.refreshPendingDeliveryContext()
            }
            .disabled(pending.isInspecting || model.isSending)
        }
    }

    private var contextTray: some View {
        let trayShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return Group {
            if pending.isInspecting && pending.context == nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                        .frame(width: 14, height: 14)

                    Text("Checking active window…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.inkSecondary)
                }
            } else if let context = pending.context, !context.isRunning {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(Theme.statusWarning)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)

                        Text("\(targetName) isn't running")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                    }

                    Text("Open the app and select a conversation first.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.leading, 14)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                runningContextContent(context: pending.context)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(trayShape.fill(Theme.settingsTrayFill))
        .overlay {
            if reduceTransparency || colorSchemeContrast == .increased {
                trayShape
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private func runningContextContent(context: InspectedTargetContext?) -> some View {
        let windowTitle = DeliveryStringHelpers.nonEmpty(context?.windowTitle)
        let conversationTitle = DeliveryStringHelpers.nonEmpty(context?.conversationTitle)
        let inputHint = DeliveryStringHelpers.nonEmpty(context?.inputHint)
        let hasVisibleWindow = context?.hasVisibleWindow ?? true

        return VStack(alignment: .leading, spacing: 9) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    contextFieldLabel("Frontmost Window")

                    if let windowTitle {
                        Text(windowTitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(windowTitle)
                    } else if !hasVisibleWindow {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.statusWarning)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                            Text("No visible window detected")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.statusWarning)
                                .lineLimit(1)
                        }
                    } else {
                        Text("Visible window")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                    }
                }

                if let conversationTitle {
                    GridRow {
                        contextFieldLabel("Conversation")

                        Text(conversationTitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(conversationTitle)
                    }
                } else if pending.target.pasteMode != .terminalText {
                    GridRow {
                        contextFieldLabel("Conversation")

                        Text("Not detected — check active chat")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                if let inputHint {
                    GridRow {
                        contextFieldLabel("Input")

                        Text(inputHint)
                            .font(.system(size: 12.5))
                            .foregroundStyle(
                                context?.hasInputFocus == true ? Theme.inkPrimary : Theme.inkSecondary
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(inputHint)
                    }
                }
            }

            deliveryBehaviorReminder
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func contextFieldLabel(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.inkTertiary)
            .gridColumnAlignment(.leading)
    }

    @ViewBuilder
    private var deliveryBehaviorReminder: some View {
        switch pending.target {
        case .tivano:
            Text("Adds to the active Tivano chat as a draft.")
        case .application(_, _, let pasteMode):
            switch pasteMode {
            case .richDraft:
                Text("Pastes into the frontmost chat window as a draft — never auto-sent.")
            case .terminalText:
                Text("Pastes text with image paths into the frontmost terminal — Return won't be pressed.")
            }
        }
    }

    private var accessibilityNoticeBox: some View {
        let boxShape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return HStack(alignment: .center, spacing: 9) {
            Circle()
                .fill(Theme.statusWarning)
                .frame(width: 6.5, height: 6.5)
                .accessibilityHidden(true)

            Text("Automatic paste needs Accessibility access.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(boxShape.fill(Theme.settingsTrayFill))
        .overlay {
            boxShape
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private var bottomActionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                switchToTargetButton(compact: false)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                trailingActionButtons
            }

            HStack(spacing: 8) {
                switchToTargetButton(compact: true)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 6)

                trailingActionButtons
            }
        }
    }

    private func switchToTargetButton(compact: Bool) -> some View {
        Button {
            model.activateTargetApp(pending.target)
        } label: {
            if compact {
                Text("Switch")
            } else {
                Text("Switch to \(targetName)")
            }
        }
        .markodePill(.regular, role: .neutral)
        .disabled(!isTargetRunning || model.isSending)
        .help(String(localized: "Switch to \(targetName)"))
    }

    private var trailingActionButtons: some View {
        HStack(spacing: 8) {
            Button("Cancel") {
                model.cancelPendingDelivery()
            }
            .markodePill(.regular, role: .neutral)
            .keyboardShortcut(.cancelAction)
            .disabled(model.isSending)

            if needsAccessibilityPermission {
                Button {
                    Task {
                        await model.confirmPendingDelivery(copyOnlyFallback: true)
                    }
                } label: {
                    if model.isSending {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                                .frame(width: 12, height: 12)
                            Text("Copy & Open")
                        }
                    } else {
                        Text("Copy & Open")
                    }
                }
                .markodePill(.regular, role: .neutral)
                .disabled(!canConfirmDelivery)

                Button("Grant Access") {
                    model.permissions.requestPermission(.accessibility)
                }
                .markodePill(.regular, role: .prominent)
                .disabled(model.isSending)
            } else {
                Button {
                    Task {
                        await model.confirmPendingDelivery(copyOnlyFallback: false)
                    }
                } label: {
                    if model.isSending {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                                .frame(width: 12, height: 12)
                            Text("Confirm & Send")
                        }
                    } else {
                        Text("Confirm & Send")
                    }
                }
                .markodePill(.regular, role: .prominent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canConfirmDelivery)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - String Helpers

private enum DeliveryStringHelpers {
    nonisolated static func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    nonisolated static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        return nonEmpty(value)
    }

    nonisolated static func distinctSubtitle(_ candidate: String?, from title: String) -> String? {
        guard let clean = nonEmpty(candidate) else { return nil }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean == cleanTitle ? nil : clean
    }
}
