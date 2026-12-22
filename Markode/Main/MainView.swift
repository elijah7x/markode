import AppKit
import MarkodeCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let onStartCapture: () -> Void

    private static let batchSize = 36

    @State private var selectedStatus: FragmentStatus = .staged
    @State private var selection: Set<UUID> = []
    @State private var knownStagedIDs: Set<UUID> = []
    @State private var hasAppeared = false
    @State private var confirmDeleteSelection = false
    @State private var idsPendingDelete: [UUID] = []
    @State private var groupVisibleLimits: [Date: Int] = [:]
    @State private var stagedExpansionOverrides: [Date: Bool] = [:]
    @State private var deliveredExpansionOverrides: [Date: Bool] = [:]
    @State private var cardActions = FragmentCardActions()

    private var isShowingOverlay: Bool {
        model.isShowingSettings || model.isShowingHushwood
    }

    private var visibleFragments: [Fragment] {
        switch selectedStatus {
        case .staged:
            model.stagedFragments
        case .delivered:
            model.deliveredFragments
        }
    }

    private var visibleIDSet: Set<UUID> {
        Set(visibleFragments.map(\.id))
    }

    private var selectedIDsInPoolOrder: [UUID] {
        let active = selection.intersection(visibleIDSet)
        return model.snapshot.fragments.compactMap { fragment in
            active.contains(fragment.id) ? fragment.id : nil
        }
    }

    private var allVisibleSelected: Bool {
        let ids = visibleIDSet
        return !ids.isEmpty && ids.isSubset(of: selection)
    }

    private var missingRequiredPermission: Bool {
        let missingRequiredAccessibility = model.preferences.selectedDeliveryTarget.requiresAccessibility
            && !model.permissions.accessibilityGranted
        return !model.permissions.screenRecordingGranted || missingRequiredAccessibility
    }

    private var settingsBadgeColor: Color? {
        if missingRequiredPermission {
            return Theme.statusWarning
        }
        if model.hasAvailableUpdate {
            return Theme.accent
        }
        return nil
    }

    private var settingsBadgeAccessibilityText: String? {
        if missingRequiredPermission {
            return String(localized: "Permission needed")
        }
        if model.hasAvailableUpdate {
            return String(localized: "Update available")
        }
        return nil
    }

    private var canAdvertiseShortcut: Bool {
        model.preferences.hotkeyEnabled && !model.hotkeyRegistrationFailed
    }

    private var captureButtonHelp: String {
        if canAdvertiseShortcut {
            String(localized: "New Capture (\(model.preferences.hotkey.displayString))")
        } else {
            String(localized: "New Capture")
        }
    }

    private var deleteConfirmationTitle: String {
        if idsPendingDelete.count == 1 {
            String(localized: "Delete this mark?")
        } else {
            String(localized: "Delete \(idsPendingDelete.count) selected marks?")
        }
    }

    var body: some View {
        let isShowingConfirm = model.pendingDelivery != nil

        ZStack {
            Theme.canvas
                .ignoresSafeArea()

            Group {
                if isShowingOverlay {
                    SettingsView()
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    workspaceDetail
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .blur(radius: isShowingConfirm ? 14 : 0)
            .opacity(isShowingConfirm ? 0.55 : 1)
            .scaleEffect(isShowingConfirm ? (reduceMotion ? 1 : 0.992) : 1)
            .allowsHitTesting(!isShowingConfirm)
            .accessibilityHidden(isShowingConfirm)

            if let pending = model.pendingDelivery {
                ConfirmDeliverySheet(pending: pending)
                    .transition(reduceMotion ? .identity : .opacity)
                    .zIndex(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                noticePill(notice)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .transition(
                        reduceMotion
                            ? .identity
                            : .move(edge: .bottom).combined(with: .opacity)
                    )
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isShowingOverlay)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: isShowingConfirm)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.notice)
        .frame(minWidth: 640, minHeight: 460)
        .ignoresSafeArea()
        .onAppear {
            bindCardActions()
            model.permissions.refreshStatuses()
            syncInitialSelection()
            if !model.isMarking {
                Task {
                    await model.refreshTargets()
                }
                if model.pendingDelivery != nil {
                    model.refreshPendingDeliveryContext()
                }
            }
        }
        .task(id: model.isMarking) {
            guard !model.isMarking else { return }
            for await _ in NotificationCenter.default.notifications(
                named: NSApplication.didBecomeActiveNotification
            ) {
                guard !Task.isCancelled, !model.isMarking else { break }
                model.permissions.refreshStatuses()
                await model.refreshTargets()
                if model.pendingDelivery != nil {
                    model.refreshPendingDeliveryContext()
                }
            }
        }
        .onChange(of: model.isShowingSettings) { _, _ in
            model.permissions.refreshStatuses()
        }
        .onChange(of: model.permissions.accessibilityGranted) { _, granted in
            if granted, model.pendingDelivery != nil {
                model.refreshPendingDeliveryContext()
            }
        }
        .onChange(of: model.snapshot.fragments) { _, _ in
            reconcileSelection()
        }
        .onChange(of: selectedStatus) { _, _ in
            groupVisibleLimits.removeAll()
            selection.formIntersection(visibleIDSet)
        }
        .confirmationDialog(
            Text(deleteConfirmationTitle),
            isPresented: $confirmDeleteSelection,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                let ids = idsPendingDelete
                idsPendingDelete = []
                Task {
                    await model.delete(ids)
                }
            }
            Button("Cancel", role: .cancel) {
                idsPendingDelete = []
            }
        } message: {
            if idsPendingDelete.count == 1 {
                Text("This removes the mark, its saved screenshots, and any exported copies containing it from Markode.")
            } else {
                Text("This removes the selected marks, their saved screenshots, and any exported copies containing them from Markode.")
            }
        }
    }

    private var workspaceDetail: some View {
        let fragments = visibleFragments
        let groups = buildDayGroups(from: fragments, status: selectedStatus)
        let sections = batchedSections(from: groups)

        return VStack(spacing: 0) {
            workspaceHeader

            if !model.permissions.screenRecordingGranted {
                permissionBanner
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
            }

            if fragments.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        ForEach(sections) { section in
                            VStack(alignment: .leading, spacing: 8) {
                                DayGroupHeader(
                                    title: Self.dayTitle(for: section.group.day),
                                    count: section.group.fragments.count,
                                    isExpanded: section.isExpanded,
                                    allSelected: isGroupFullySelected(section.group),
                                    onToggleExpand: {
                                        if reduceMotion {
                                            toggleGroup(section.group, at: section.groupIndex)
                                        } else {
                                            withAnimation(.easeOut(duration: 0.16)) {
                                                toggleGroup(section.group, at: section.groupIndex)
                                            }
                                        }
                                    },
                                    onToggleSelectGroup: {
                                        toggleGroupSelection(section.group)
                                    }
                                )

                                if section.isExpanded && !section.visibleItems.isEmpty {
                                    switch model.preferences.workspaceLayout {
                                    case .grid:
                                        LazyVGrid(
                                            columns: [GridItem(.adaptive(minimum: 224), spacing: 14)],
                                            spacing: 14
                                        ) {
                                            ForEach(section.visibleItems) { fragment in
                                                fragmentCardView(for: fragment)
                                            }
                                        }
                                    case .list:
                                        LazyVStack(spacing: 6) {
                                            ForEach(section.visibleItems) { fragment in
                                                fragmentCardView(for: fragment)
                                            }
                                        }
                                    }

                                    if section.remainingCount > 0 {
                                        HStack {
                                            Spacer(minLength: 0)
                                            Button("Show More (\(section.remainingCount) remaining)") {
                                                groupVisibleLimits[section.group.day] = section.visibleItems.count + Self.batchSize
                                            }
                                            .markodePill(.regular, role: .neutral)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.top, 4)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [Theme.canvas, Theme.canvas.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fragmentCardView(for fragment: Fragment) -> some View {
        FragmentCard(
            fragment: fragment,
            session: model.session(for: fragment.sessionID),
            layout: model.preferences.workspaceLayout,
            isSelected: selection.contains(fragment.id),
            actions: cardActions
        )
    }

    private var workspaceHeader: some View {
        let selectedIDs = selectedIDsInPoolOrder
        let selectedCount = selectedIDs.count

        return HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                headerBarContent(
                    density: .normal,
                    selectedIDs: selectedIDs,
                    selectedCount: selectedCount
                )
                headerBarContent(
                    density: .medium,
                    selectedIDs: selectedIDs,
                    selectedCount: selectedCount
                )
                headerBarContent(
                    density: .compact,
                    selectedIDs: selectedIDs,
                    selectedCount: selectedCount
                )
            }
            .frame(maxWidth: .infinity)

            ActionsMenuButton(
                hasSelection: selectedCount > 0,
                hasLastBundle: model.lastBundle != nil,
                isSending: model.isSending,
                onCopyDraft: {
                    Task {
                        await model.copyDraft(selectedIDs)
                    }
                },
                onRevealImages: {
                    Task {
                        await model.revealImages(selectedIDs)
                    }
                },
                onMarkStaged: {
                    Task {
                        await model.setStatus(selectedIDs, to: .staged)
                    }
                },
                onMarkDelivered: {
                    Task {
                        await model.setStatus(selectedIDs, to: .delivered)
                    }
                },
                onRevealLastBundle: {
                    if let bundle = model.lastBundle {
                        NSWorkspace.shared.activateFileViewerSelecting([bundle.directory])
                    }
                },
                onDelete: {
                    requestDelete(selectedIDs)
                }
            )
            .fixedSize()

            settingsButton
                .fixedSize()
        }
        .padding(.leading, 88)
        .padding(.trailing, 16)
        .frame(height: 52)
        .background(WindowDragArea())
    }

    private func headerBarContent(
        density: DeliverySplitButtonDensity,
        selectedIDs: [UUID],
        selectedCount: Int
    ) -> some View {
        let spacing: CGFloat = density == .compact ? 6 : 8

        return HStack(spacing: spacing) {
            switch density {
            case .normal:
                HStack(spacing: 8) {
                    statusSegmentedControl
                    if !visibleFragments.isEmpty {
                        selectedCountLabel(selectedCount)
                        selectAllToggleButton
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

            case .medium:
                HStack(spacing: 8) {
                    statusSegmentedControl
                    if !visibleFragments.isEmpty {
                        selectAllToggleButton
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

            case .compact:
                if visibleFragments.isEmpty {
                    statusSegmentedControl
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            statusSegmentedControl
                            selectAllToggleButton
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        statusSegmentedControl
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }

            Spacer(minLength: spacing)

            HStack(spacing: spacing) {
                if density == .compact {
                    CompactCaptureIconButton(
                        help: captureButtonHelp,
                        action: onStartCapture
                    )
                    .disabled(model.isMarking)
                } else {
                    Button(action: onStartCapture) {
                        HStack(spacing: 5) {
                            Image(systemName: "viewfinder")
                                .font(.system(size: 11.5, weight: .medium))

                            Text("New Capture")
                        }
                    }
                    .markodePill(.regular, role: .neutral)
                    .disabled(model.isMarking)
                    .help(captureButtonHelp)
                }

                DeliverySplitButton(
                    density: density,
                    selectedCount: selectedCount,
                    isDisabled: selectedCount == 0 || model.isSending || isShowingOverlay || model.pendingDelivery != nil,
                    canCopyDraft: selectedCount > 0 && !model.isSending,
                    onCopyDraft: {
                        Task {
                            await model.copyDraft(selectedIDs)
                        }
                    },
                    onSend: {
                        model.beginDeliveryConfirmation(for: selectedIDs)
                    }
                )

                LayoutToggleControl(
                    layout: Binding(
                        get: { model.preferences.workspaceLayout },
                        set: { model.preferences.workspaceLayout = $0 }
                    )
                )
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var statusSegmentedControl: some View {
        MarkodeSegmentedControl(
            selection: $selectedStatus,
            options: [.staged, .delivered]
        ) { status in
            statusSegmentLabel(for: status)
        }
    }

    private var settingsButton: some View {
        MarkodeIconButton(
            systemName: "gearshape",
            size: 28,
            isActive: false,
            help: String(localized: "Settings…"),
            accessibilityValue: settingsBadgeAccessibilityText
        ) {
            if reduceMotion {
                model.openSettings()
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    model.openSettings()
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let badgeColor = settingsBadgeColor {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 6, height: 6)
                    .padding(3.5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func statusSegmentLabel(for status: FragmentStatus) -> some View {
        let count = status == .staged ? model.stagedCount : model.deliveredCount
        let isSelected = selectedStatus == status

        return HStack(spacing: 5) {
            switch status {
            case .staged:
                Text("Staged")
            case .delivered:
                Text("Delivered")
            }

            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.inkSecondary : Theme.inkTertiary)
            }
        }
    }

    private func selectedCountLabel(_ selectedCount: Int) -> some View {
        Text("\(selectedCount) selected")
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Theme.inkSecondary)
            .lineLimit(1)
    }

    private var selectAllToggleButton: some View {
        Button {
            if allVisibleSelected {
                selection.subtract(visibleIDSet)
            } else {
                selection.formUnion(visibleIDSet)
            }
        } label: {
            if allVisibleSelected {
                Text("Deselect")
            } else {
                Text("Select All")
            }
        }
        .markodePill(.compact, role: .neutral)
    }

    private var permissionBanner: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(Theme.statusWarning)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Screen Recording permission is required to capture the screen.")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("macOS may require reopening Markode after granting Screen Recording.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Button("Grant Access") {
                model.permissions.requestPermission(.screenRecording)
            }
            .markodePill(.compact, role: .neutral)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(shape.fill(Theme.settingsTrayFill))
        .overlay {
            if reduceTransparency || colorSchemeContrast == .increased {
                shape
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                    )
                    .allowsHitTesting(false)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: selectedStatus == .staged ? "viewfinder" : "checkmark.circle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.inkTertiary)

            VStack(spacing: 6) {
                Group {
                    if selectedStatus == .staged {
                        Text("No staged marks")
                    } else {
                        Text("No delivered marks")
                    }
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.inkPrimary)

                Group {
                    if selectedStatus == .delivered {
                        Text("Marks you send to an agent appear here.")
                    } else if canAdvertiseShortcut {
                        Text("Press \(model.preferences.hotkey.displayString) or click New Capture to mark the screen.")
                    } else {
                        Text("Click New Capture to freeze the display and mark defects.")
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
            }

            if selectedStatus == .staged {
                Button("New Capture", action: onStartCapture)
                    .markodePill(.regular, role: .prominent)
                    .disabled(model.isMarking)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 32)
    }

    private func noticePill(_ notice: Notice) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(notice.isError ? Theme.statusWarning : Theme.statusReady)

            Text(notice.text)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(2)

            MarkodeIconButton(
                systemName: "xmark",
                size: 22,
                isActive: false,
                help: String(localized: "Dismiss")
            ) {
                model.dismissNotice()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 520)
        .background {
            shape
                .fill(Theme.traySurface)
                .shadow(color: .black.opacity(0.10), radius: 14, y: 4)
        }
        .overlay {
            shape
                .strokeBorder(
                    Theme.hairlineStrong,
                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                )
                .allowsHitTesting(false)
        }
    }

    private func bindCardActions() {
        cardActions.selectedCount = {
            selection.intersection(visibleIDSet).count
        }
        cardActions.setSelected = { id, isSelected in
            if isSelected {
                selection.insert(id)
            } else {
                selection.remove(id)
            }
        }
        cardActions.toggleStatus = { fragment in
            let id = fragment.id
            let nextStatus: FragmentStatus = fragment.status == .staged ? .delivered : .staged
            Task {
                await model.setStatus([id], to: nextStatus)
            }
        }
        cardActions.requestDeleteSingle = { id in
            requestDelete([id])
        }
        cardActions.requestDeleteSelected = {
            requestDelete(selectedIDsInPoolOrder)
        }
    }

    private func requestDelete(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        idsPendingDelete = ids
        confirmDeleteSelection = true
    }

    private func syncInitialSelection() {
        let stagedIDs = Set(model.stagedFragments.map(\.id))
        if !hasAppeared {
            selection = stagedIDs.intersection(visibleIDSet)
            knownStagedIDs = stagedIDs
            hasAppeared = true
        } else {
            reconcileSelection()
        }
    }

    private func reconcileSelection() {
        let currentStaged = Set(model.stagedFragments.map(\.id))
        let newlyStaged = currentStaged.subtracting(knownStagedIDs)
        knownStagedIDs = currentStaged

        selection.formIntersection(visibleIDSet)
        selection.formUnion(newlyStaged.intersection(visibleIDSet))
    }

    private func buildDayGroups(from fragments: [Fragment], status: FragmentStatus) -> [DayGroup] {
        guard !fragments.isEmpty else { return [] }
        let calendar = Calendar.current
        var grouped: [Date: [Fragment]] = [:]
        for fragment in fragments {
            let date = status == .delivered ? (fragment.deliveredAt ?? fragment.createdAt) : fragment.createdAt
            let day = calendar.startOfDay(for: date)
            grouped[day, default: []].append(fragment)
        }
        return grouped
            .map { DayGroup(day: $0.key, fragments: $0.value) }
            .sorted { $0.day > $1.day }
    }

    private func explicitExpansionOverride(for day: Date) -> Bool? {
        switch selectedStatus {
        case .staged:
            stagedExpansionOverrides[day]
        case .delivered:
            deliveredExpansionOverrides[day]
        }
    }

    private func isGroupExpanded(_ group: DayGroup, at index: Int) -> Bool {
        if let explicit = explicitExpansionOverride(for: group.day) {
            return explicit
        }
        switch selectedStatus {
        case .staged:
            return true
        case .delivered:
            return index == 0
        }
    }

    private func toggleGroup(_ group: DayGroup, at index: Int) {
        let next = !isGroupExpanded(group, at: index)
        switch selectedStatus {
        case .staged:
            stagedExpansionOverrides[group.day] = next
        case .delivered:
            deliveredExpansionOverrides[group.day] = next
        }
    }

    private func batchedSections(from groups: [DayGroup]) -> [BatchedDaySection] {
        var sections: [BatchedDaySection] = []
        sections.reserveCapacity(groups.count)

        for (index, group) in groups.enumerated() {
            let expanded = isGroupExpanded(group, at: index)
            if expanded {
                let limit = groupVisibleLimits[group.day] ?? Self.batchSize
                let take = min(group.fragments.count, limit)
                let remaining = group.fragments.count - take
                sections.append(
                    BatchedDaySection(
                        group: group,
                        groupIndex: index,
                        isExpanded: true,
                        visibleItems: Array(group.fragments.prefix(take)),
                        remainingCount: remaining
                    )
                )
            } else {
                sections.append(
                    BatchedDaySection(
                        group: group,
                        groupIndex: index,
                        isExpanded: false,
                        visibleItems: [],
                        remainingCount: 0
                    )
                )
            }
        }

        return sections
    }

    private func isGroupFullySelected(_ group: DayGroup) -> Bool {
        let ids = Set(group.fragments.map(\.id))
        return !ids.isEmpty && ids.isSubset(of: selection)
    }

    private func toggleGroupSelection(_ group: DayGroup) {
        let ids = Set(group.fragments.map(\.id))
        if !ids.isEmpty && ids.isSubset(of: selection) {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
    }

    private static func dayTitle(for day: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        if calendar.isDateInToday(day) {
            return String(localized: "Today")
        }
        if calendar.isDateInYesterday(day) {
            return String(localized: "Yesterday")
        }
        if calendar.isDate(day, equalTo: now, toGranularity: .year) {
            return day.formatted(.dateTime.month(.abbreviated).day())
        }
        return day.formatted(.dateTime.year().month(.abbreviated).day())
    }
}

private struct CompactCaptureIconButton: View {
    let help: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "viewfinder")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.inkPrimary)
                .frame(width: 28, height: 28)
        }
        .buttonStyle(
            CircleControlButtonStyle(
                isHovering: isHovering,
                reduceMotion: reduceMotion,
                increasedContrast: colorSchemeContrast == .increased
            )
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .opacity(isEnabled ? 1 : 0.42)
        .help(help)
        .accessibilityLabel(Text("New Capture"))
    }

    private struct CircleControlButtonStyle: ButtonStyle {
        let isHovering: Bool
        let reduceMotion: Bool
        let increasedContrast: Bool

        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            let activePress = configuration.isPressed && isEnabled
            let activeHover = isHovering && isEnabled
            let fill: Color = if activePress {
                Theme.controlActive
            } else if activeHover {
                Theme.controlHover
            } else {
                Theme.controlFill
            }

            configuration.label
                .background(Circle().fill(fill))
                .overlay {
                    Circle()
                        .strokeBorder(
                            increasedContrast ? Theme.hairlineStrong : Theme.hairline,
                            lineWidth: increasedContrast ? 1 : 0.5
                        )
                }
                .contentShape(Circle())
                .scaleEffect(activePress && !reduceMotion ? 0.96 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}

private struct ActionsMenuButton: View {
    let hasSelection: Bool
    let hasLastBundle: Bool
    let isSending: Bool
    let onCopyDraft: () -> Void
    let onRevealImages: () -> Void
    let onMarkStaged: () -> Void
    let onMarkDelivered: () -> Void
    let onRevealLastBundle: () -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovering = false

    var body: some View {
        Menu {
            Button("Copy Draft", action: onCopyDraft)
                .disabled(!hasSelection || isSending)

            Button("Show Images in Finder", action: onRevealImages)
                .disabled(!hasSelection || isSending)

            Divider()

            Button("Mark as Staged", action: onMarkStaged)
                .disabled(!hasSelection || isSending)

            Button("Mark as Delivered", action: onMarkDelivered)
                .disabled(!hasSelection || isSending)

            Divider()

            Button("Show Last Bundle in Finder", action: onRevealLastBundle)
                .disabled(!hasLastBundle)

            Divider()

            Button("Delete", role: .destructive, action: onDelete)
                .disabled(!hasSelection || isSending)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.inkPrimary)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(isHovering && !isSending ? Theme.controlHover : Theme.controlFill)
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                            lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                        )
                )
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isSending)
        .opacity(isSending ? 0.45 : 1)
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
        .help(String(localized: "Actions"))
        .accessibilityLabel(Text("Actions"))
    }
}

private struct DayGroup: Identifiable {
    let day: Date
    let fragments: [Fragment]
    var id: Date { day }
}

private struct BatchedDaySection: Identifiable {
    let group: DayGroup
    let groupIndex: Int
    let isExpanded: Bool
    let visibleItems: [Fragment]
    let remainingCount: Int
    var id: Date { group.id }
}

private struct DayGroupHeader: View {
    let title: String
    let count: Int
    let isExpanded: Bool
    let allSelected: Bool
    let onToggleExpand: () -> Void
    let onToggleSelectGroup: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @FocusState private var isSelectGroupFocused: Bool

    var body: some View {
        let showsSelectGroup = isHovering || isSelectGroupFocused

        HStack(spacing: 6) {
            Button(action: onToggleExpand) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)

                    Text("\(count)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(Theme.inkTertiary)

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.inkTertiary)
                        .opacity(isExpanded ? (showsSelectGroup ? 1 : 0) : 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            if isExpanded {
                Button(action: onToggleSelectGroup) {
                    if allSelected {
                        Text("Deselect Group")
                    } else {
                        Text("Select Group")
                    }
                }
                .markodePill(.compact, role: .neutral)
                .focused($isSelectGroupFocused)
                .opacity(showsSelectGroup ? 1 : 0)
            }
        }
        .frame(height: 26)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
    }
}

private struct LayoutToggleControl: View {
    @Binding var layout: WorkspaceLayout

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var hoveredLayout: WorkspaceLayout?

    private var showsRailBorder: Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }

    var body: some View {
        HStack(spacing: 2) {
            toggleButton(
                for: .grid,
                systemName: "square.grid.2x2",
                help: String(localized: "Grid View")
            )
            toggleButton(
                for: .list,
                systemName: "list.bullet",
                help: String(localized: "List View")
            )
        }
        .padding(3)
        .frame(height: 28)
        .background(Capsule(style: .continuous).fill(Theme.controlFill))
        .overlay {
            if showsRailBorder {
                Capsule(style: .continuous)
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                    )
                    .allowsHitTesting(false)
            }
        }
        .fixedSize()
    }

    private func toggleButton(
        for target: WorkspaceLayout,
        systemName: String,
        help: String
    ) -> some View {
        let isActive = layout == target
        let isHovered = hoveredLayout == target

        return Button {
            layout = target
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isActive || isHovered ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(width: 24, height: 22)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            isActive
                                ? Theme.traySurface
                                : (isHovered ? Theme.controlHover : Color.clear)
                        )
                )
                .overlay {
                    if isActive {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                                lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                            )
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredLayout = target
            } else if hoveredLayout == target {
                hoveredLayout = nil
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isActive)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovered)
        .help(help)
        .accessibilityLabel(Text(help))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}
