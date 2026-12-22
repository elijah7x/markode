import AppKit
import MarkodeCore
import SwiftUI

// MARK: - App Icon Cache & View

private enum TargetAppIconCache {
    private static let maxEntries = 32
    private static let tivanoBundleIDs = [
        "dev.tivano.Tivano",
        "dev.tivano.Tivano.preview",
        "dev.tivano.Tivano.dev",
    ]

    private static var iconsByBundleID: [String: NSImage] = [:]
    private static var order: [String] = []

    static func tivanoIcon() -> NSImage? {
        for bundleID in tivanoBundleIDs {
            if let cached = cachedIcon(for: bundleID) {
                return cached
            }
        }
        for bundleID in tivanoBundleIDs {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
               let icon = running.icon {
                storeIcon(icon, for: bundleID)
                return icon
            }
        }
        for bundleID in tivanoBundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                storeIcon(icon, for: bundleID)
                return icon
            }
        }
        return nil
    }

    static func applicationIcon(bundleID: String) -> NSImage? {
        if let cached = cachedIcon(for: bundleID) {
            return cached
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let icon = running.icon {
            storeIcon(icon, for: bundleID)
            return icon
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            storeIcon(icon, for: bundleID)
            return icon
        }
        return nil
    }

    private static func cachedIcon(for bundleID: String) -> NSImage? {
        guard let icon = iconsByBundleID[bundleID] else { return nil }
        touch(bundleID)
        return icon
    }

    private static func storeIcon(_ icon: NSImage, for bundleID: String) {
        iconsByBundleID[bundleID] = icon
        touch(bundleID)
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            iconsByBundleID.removeValue(forKey: oldest)
        }
    }

    private static func touch(_ bundleID: String) {
        if let index = order.firstIndex(of: bundleID) {
            order.remove(at: index)
        }
        order.append(bundleID)
    }
}

struct TargetAppIconView: View {
    let target: DeliveryTarget
    let size: CGFloat

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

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

        case .application(let bundleID, _):
            if let icon = TargetAppIconCache.applicationIcon(bundleID: bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            } else {
                let shape = RoundedRectangle(cornerRadius: max(3.5, size * 0.24), style: .continuous)
                ZStack {
                    shape
                        .fill(Theme.controlFill)
                        .overlay {
                            shape
                                .strokeBorder(
                                    colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                                )
                        }

                    Image(systemName: "app.fill")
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

enum DeliverySplitButtonDensity {
    case normal
    case medium
    case compact

    var targetNameMaxWidth: CGFloat? {
        switch self {
        case .normal: 112
        case .medium: 68
        case .compact: nil
        }
    }
}

struct DeliverySplitButton: View {
    @Environment(AppModel.self) private var model

    let density: DeliverySplitButtonDensity
    let selectedCount: Int
    let isDisabled: Bool
    let canCopyDraft: Bool
    let onCopyDraft: () -> Void
    let onSend: () -> Void

    @State private var isPopoverPresented = false

    init(
        density: DeliverySplitButtonDensity = .normal,
        selectedCount: Int,
        isDisabled: Bool,
        canCopyDraft: Bool,
        onCopyDraft: @escaping () -> Void,
        onSend: @escaping () -> Void
    ) {
        self.density = density
        self.selectedCount = selectedCount
        self.isDisabled = isDisabled
        self.canCopyDraft = canCopyDraft
        self.onCopyDraft = onCopyDraft
        self.onSend = onSend
    }

    private var selectedTarget: DeliveryTarget {
        model.preferences.selectedDeliveryTarget
    }

    private var showsTivanoNotReadyDot: Bool {
        guard !model.isMarking, selectedTarget.isTivano else { return false }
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
        guard !model.isMarking, selectedTarget.isTivano else {
            return String(localized: "Delivery target: \(selectedTarget.displayName)")
        }
        if case .notRunning = model.tivano {
            return String(localized: "\(selectedTarget.displayName) isn't running")
        }
        return Theme.tivanoStatusLabel(for: model.tivano)
    }

    var body: some View {
        HStack(spacing: 1.5) {
            selectorButton

            Button(action: onSend) {
                HStack(spacing: 5) {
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
                    isActive: false,
                    isCompact: density == .compact
                )
            )
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(isDisabled)
            .help(String(localized: "Send to \(selectedTarget.displayName)"))
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var selectorButton: some View {
        let base = Button {
            let next = !isPopoverPresented
            isPopoverPresented = next
            if next && !model.isMarking {
                Task {
                    await model.refreshTargets()
                }
            }
        } label: {
            HStack(spacing: density == .compact ? 4 : 5) {
                TargetAppIconView(target: selectedTarget, size: 14)

                if showsTivanoNotReadyDot {
                    Circle()
                        .fill(Theme.statusWarning)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }

                if let maxWidth = density.targetNameMaxWidth {
                    MaxWidthClampLayout(maxWidth: maxWidth) {
                        Text(selectedTarget.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(.leading, density == .compact ? 0 : 1)
                    .fixedSize()
            }
        }
        .buttonStyle(
            SplitSegmentButtonStyle(
                segment: .leading,
                role: .neutral,
                isActive: isPopoverPresented,
                isCompact: density == .compact
            )
        )
        .disabled(isSelectorDisabled)
        .help(selectorHelpText)
        .accessibilityLabel(Text("Delivery target: \(selectedTarget.displayName)"))
        .anchoredPopover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            DeliveryTargetPopoverContent(
                model: model,
                selectedTarget: selectedTarget,
                canCopyDraft: canCopyDraft,
                onSelectTarget: { target in
                    model.selectDeliveryTarget(target)
                    isPopoverPresented = false
                },
                onCopyDraft: onCopyDraft,
                onDismiss: { isPopoverPresented = false }
            )
            .environment(model)
        }

        return Group {
            if showsTivanoNotReadyDot {
                base.accessibilityValue(Text(Theme.tivanoStatusLabel(for: model.tivano)))
            } else {
                base
            }
        }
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

    func leadingPadding(isCompact: Bool) -> CGFloat {
        switch self {
        case .leading: isCompact ? 8 : 9
        case .trailing: isCompact ? 9 : 10
        }
    }

    func trailingPadding(isCompact: Bool) -> CGFloat {
        switch self {
        case .leading: isCompact ? 7 : 8
        case .trailing: isCompact ? 10 : 12
        }
    }
}

private struct SplitSegmentButtonStyle: ButtonStyle {
    let segment: SplitSegmentSide
    let role: PillControlRole
    let isActive: Bool
    let isCompact: Bool

    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(
            configuration: configuration,
            segment: segment,
            role: role,
            isActive: isActive,
            isCompact: isCompact
        )
    }

    private struct SegmentBody: View {
        let configuration: Configuration
        let segment: SplitSegmentSide
        let role: PillControlRole
        let isActive: Bool
        let isCompact: Bool

        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var colorSchemeContrast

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
                Theme.dangerConfirmFill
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
                colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline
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
                .padding(.leading, segment.leadingPadding(isCompact: isCompact))
                .padding(.trailing, segment.trailingPadding(isCompact: isCompact))
                .frame(height: 28)
                .background(backgroundColor, in: shape)
                .overlay {
                    if let borderColor {
                        shape
                            .strokeBorder(
                                borderColor,
                                lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                            )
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
    let selectedTarget: DeliveryTarget
    let canCopyDraft: Bool
    let onSelectTarget: (DeliveryTarget) -> Void
    let onCopyDraft: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isOtherAppsExpanded = false
    @State private var isHoveringOtherHeader = false

    private var tivanoDiscovered: DiscoveredTarget? {
        model.discoveredTargets.first(where: { $0.target.isTivano })
    }

    private var isTivanoRunning: Bool {
        if tivanoDiscovered?.isRunning == true {
            return true
        }
        switch model.tivano {
        case .ready, .unsupported:
            return true
        case .unknown, .notRunning:
            return false
        }
    }

    private var showsTivano: Bool {
        model.isTivanoInstalled || isTivanoRunning
    }

    private var runningAgents: [DiscoveredTarget] {
        model.discoveredTargets.filter { $0.isKnownAgent && !$0.target.isTivano && $0.isRunning }
    }

    private var otherRunningApps: [DiscoveredTarget] {
        model.discoveredTargets.filter { !$0.isKnownAgent && !$0.target.isTivano && $0.isRunning }
    }

    private var nothingRunning: Bool {
        !isTivanoRunning && runningAgents.isEmpty && otherRunningApps.isEmpty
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
            if showsTivano {
                let tivanoTarget = tivanoDiscovered?.target ?? .tivano
                TargetPopoverRow(
                    target: tivanoTarget,
                    title: tivanoTarget.displayName,
                    subtitle: tivanoSubtitle,
                    showsDirectBadge: true,
                    isSelected: selectedTarget.isTivano
                ) {
                    onSelectTarget(tivanoTarget)
                }
            }

            if !runningAgents.isEmpty {
                Text("Running Agents")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(.horizontal, 8)
                    .padding(.top, showsTivano ? 4 : 2)

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(runningAgents) { item in
                        TargetPopoverRow(
                            target: item.target,
                            title: item.target.displayName,
                            subtitle: DeliveryStringHelpers.distinctSubtitle(
                                item.windowTitle,
                                from: item.target.displayName
                            ),
                            showsDirectBadge: false,
                            isSelected: selectedTarget.id == item.target.id
                        ) {
                            onSelectTarget(item.target)
                        }
                    }
                }
            }

            if !otherRunningApps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    if showsTivano || !runningAgents.isEmpty {
                        popoverDivider
                    }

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
                                showsDirectBadge: false,
                                isSelected: selectedTarget.id == item.target.id
                            ) {
                                onSelectTarget(item.target)
                            }
                        }
                    }
                }
            }

            if nothingRunning {
                if showsTivano {
                    popoverDivider
                }

                HStack(alignment: .center, spacing: 10) {
                    Text("No target apps are running.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Button("Copy Draft") {
                        onDismiss()
                        onCopyDraft()
                    }
                    .markodePill(.compact, role: .neutral)
                    .disabled(!canCopyDraft)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .padding(10)
        .frame(width: 304, alignment: .leading)
    }

    private var popoverDivider: some View {
        Rectangle()
            .fill(colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline)
            .frame(height: colorSchemeContrast == .increased ? 1 : 0.5)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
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
}

private struct TargetPopoverRow: View {
    let target: DeliveryTarget
    let title: String
    let subtitle: String?
    let showsDirectBadge: Bool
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

                        if showsDirectBadge {
                            Text("Direct")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Theme.accentSoft, in: Capsule(style: .continuous))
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
}

// MARK: - Jing-Style In-Window Confirm Delivery Sheet

struct ConfirmDeliverySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let pending: PendingDelivery

    @State private var isTargetPopoverPresented = false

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

    private var hasRequiredVisibleWindow: Bool {
        pending.target.isTivano || pending.context?.hasVisibleWindow == true
    }

    private var canConfirmDelivery: Bool {
        !pending.isInspecting
            && pending.context != nil
            && isTargetRunning
            && hasRequiredVisibleWindow
            && !model.isSending
    }

    private var lacksAccessibilityPermission: Bool {
        pending.target.requiresAccessibility && !model.permissions.accessibilityGranted
    }

    private var summaryText: String {
        let marksPart = pending.itemCount == 1
            ? String(localized: "1 mark")
            : String(localized: "\(pending.itemCount) marks")
        guard !lacksAccessibilityPermission, pending.estimatedImageCount > 0 else {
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
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var cardContent: some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return VStack(alignment: .leading, spacing: 14) {
            headerRow

            ViewThatFits(in: .vertical) {
                sheetBodyContent

                ScrollView(.vertical) {
                    sheetBodyContent
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            bottomActionBar
                .padding(.top, 2)
        }
        .padding(22)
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
                cardShape.strokeBorder(
                    Theme.hairlineStrong,
                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                )
            }
        }
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.36 : 0.11),
            radius: 28,
            y: 10
        )
    }

    private var sheetBodyContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            contextTray

            Text(summaryText)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)

            if lacksAccessibilityPermission {
                accessibilityNoticeBox
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Send to")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
                .fixedSize()

            Button {
                let next = !isTargetPopoverPresented
                isTargetPopoverPresented = next
                if next {
                    Task {
                        await model.refreshTargets()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    TargetAppIconView(target: pending.target, size: 15)

                    Text(targetName)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize()
                }
            }
            .markodePill(.regular, role: .neutral)
            .disabled(model.isSending)
            .help(String(localized: "Delivery target: \(targetName)"))
            .accessibilityLabel(Text("Delivery target: \(targetName)"))
            .anchoredPopover(isPresented: $isTargetPopoverPresented, arrowEdge: .bottom) {
                DeliveryTargetPopoverContent(
                    model: model,
                    selectedTarget: pending.target,
                    canCopyDraft: !model.isSending,
                    onSelectTarget: { target in
                        isTargetPopoverPresented = false
                        model.changePendingTarget(target)
                    },
                    onCopyDraft: {
                        Task {
                            await model.copyPendingDraft()
                        }
                    },
                    onDismiss: { isTargetPopoverPresented = false }
                )
                .environment(model)
            }

            Spacer(minLength: 6)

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
                VStack(alignment: .leading, spacing: 5) {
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

                    Group {
                        if pending.target.isTivano {
                            Text("Open \(targetName) and select a conversation first.")
                        } else {
                            Text("Open \(targetName) and click into its chat box first — Markode pastes where the cursor is.")
                        }
                    }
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
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                    )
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
                                .foregroundStyle(Theme.inkPrimary)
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
                } else {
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
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if isTargetRunning {
                Button("Switch to \(targetName)") {
                    model.activateTargetApp(pending.target)
                }
                .markodePill(.compact, role: .neutral)
                .disabled(model.isSending)
            }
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
            Text("Adds to the active \(targetName) chat as a draft.")
        case .application:
            Text("Click into the chat box in \(targetName) first — Markode pastes where the cursor is.")
        }
    }

    private var accessibilityNoticeBox: some View {
        let boxShape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(Theme.statusWarning)
                .frame(width: 6.5, height: 6.5)
                .accessibilityHidden(true)

            Text("Automatic paste needs Accessibility access. Without it, only text and image file paths are copied.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button("Grant Access") {
                model.permissions.requestPermission(.accessibility)
            }
            .markodePill(.compact, role: .neutral)
            .disabled(model.isSending)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(boxShape.fill(Theme.settingsTrayFill))
        .overlay {
            boxShape
                .strokeBorder(
                    colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                )
                .allowsHitTesting(false)
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 8) {
            Button("Copy Draft") {
                Task {
                    await model.copyPendingDraft()
                }
            }
            .markodePill(.regular, role: .neutral)
            .disabled(model.isSending)

            Spacer(minLength: 8)

            Button("Cancel") {
                model.cancelPendingDelivery()
            }
            .markodePill(.regular, role: .neutral)
            .keyboardShortcut(.cancelAction)
            .disabled(model.isSending)

            confirmButton
        }
    }

    @ViewBuilder
    private var confirmButton: some View {
        if lacksAccessibilityPermission {
            Button {
                Task {
                    await model.confirmPendingDelivery(copyOnlyFallback: true)
                }
            } label: {
                confirmButtonLabel("Copy & Open")
            }
            .markodePill(.regular, role: .prominent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canConfirmDelivery)
        } else {
            Button {
                Task {
                    await model.confirmPendingDelivery(copyOnlyFallback: false)
                }
            } label: {
                confirmButtonLabel("Confirm & Send")
            }
            .markodePill(.regular, role: .prominent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canConfirmDelivery)
        }
    }

    @ViewBuilder
    private func confirmButtonLabel(_ title: LocalizedStringKey) -> some View {
        if model.isSending {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .frame(width: 12, height: 12)
                Text(title)
            }
        } else {
            Text(title)
        }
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
