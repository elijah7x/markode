import AppKit
import MarkodeCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPermissionsExpanded = false
    @State private var isHoveringPermissionsHeader = false
    @State private var pendingRetention: RetentionPeriod?
    @State private var confirmDeleteBundles = false

    private var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.10)
    }

    private var disclosureAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.20)
    }

    private var confirmAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.16)
    }

    private var permissionsSatisfiedForCurrentTarget: Bool {
        model.permissions.screenRecordingGranted
            && (model.permissions.accessibilityGranted || model.preferences.selectedDeliveryTarget.isTivano)
    }

    private var showsExpandedPermissions: Bool {
        !permissionsSatisfiedForCurrentTarget || isPermissionsExpanded
    }

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if model.isShowingHushwood {
                            HushwoodStudioPage()
                        } else {
                            settingsColumn
                        }
                    }
                    .frame(maxWidth: 580, alignment: .leading)
                    .padding(.horizontal, 36)
                    .padding(.top, 16)
                    .padding(.bottom, 64)
                    .frame(maxWidth: .infinity)
                }
                .id(model.isShowingHushwood)
                .onAppear {
                    consumeScrollTarget(using: proxy)
                }
                .onChange(of: model.settingsScrollTarget) { _, _ in
                    consumeScrollTarget(using: proxy)
                }
                .onChange(of: model.isShowingSettings) { _, showing in
                    if showing {
                        model.permissions.refreshStatuses()
                        consumeScrollTarget(using: proxy)
                    } else {
                        resetConfirmations()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .task {
            model.permissions.refreshStatuses()
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                model.permissions.refreshStatuses()
            }
        }
        .onChange(of: permissionsSatisfiedForCurrentTarget) { _, satisfied in
            if satisfied, isPermissionsExpanded {
                withAnimation(disclosureAnimation) {
                    isPermissionsExpanded = false
                }
            }
        }
        .onChange(of: model.isShowingHushwood) { _, _ in
            resetConfirmations()
        }
        .onChange(of: model.preferences.hotkeyEnabled) { _, _ in
            model.applyEntryPreferences()
        }
        .onChange(of: model.preferences.hotkey) { _, _ in
            model.applyEntryPreferences()
        }
        .onChange(of: model.preferences.floatingButtonEnabled) { _, _ in
            model.applyEntryPreferences()
        }
        .onChange(of: model.preferences.retention) { _, _ in
            Task {
                await model.applyRetention()
            }
        }
        .onChange(of: model.preferences.updateChannel) { _, _ in
            model.applyUpdateChannelChange()
        }
        .onChange(of: model.preferences.autoUpdateEnabled) { _, _ in
            model.applyAutoUpdatePreference()
        }
    }

    // MARK: - Columns & Header

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 36) {
            captureSection
                .id(SettingsSection.capture)
            permissionsSection
                .id(SettingsSection.permissions)
            deliverySection
                .id(SettingsSection.delivery)
            storageSection
                .id(SettingsSection.storage)
            aboutSection
                .id(SettingsSection.about)
        }
    }

    private var headerRow: some View {
        GeometryReader { proxy in
            let inset = max(36, (proxy.size.width - 580) / 2)
            HStack(spacing: 12) {
                if model.isShowingHushwood {
                    SettingsWhisperBackButton(title: "Settings") {
                        withAnimation(hoverAnimation) {
                            model.isShowingHushwood = false
                        }
                    }
                } else {
                    SettingsWhisperBackButton(title: "Back") {
                        withAnimation(hoverAnimation) {
                            model.closeSettings()
                        }
                    }
                }

                Spacer(minLength: 12)

                if !model.isShowingHushwood {
                    SettingsHushwoodHeaderButton {
                        withAnimation(hoverAnimation) {
                            model.isShowingHushwood = true
                        }
                    }
                }
            }
            .padding(.leading, max(88, inset))
            .padding(.trailing, inset)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 52)
        .background(WindowDragArea())
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Theme.inkSecondary)
            .padding(.leading, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func consumeScrollTarget(using proxy: ScrollViewProxy) {
        guard let target = model.settingsScrollTarget else { return }

        if target == .hushwood {
            if reduceMotion {
                model.isShowingHushwood = true
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    model.isShowingHushwood = true
                }
            }
            model.settingsScrollTarget = nil
            return
        }

        if model.isShowingHushwood {
            model.isShowingHushwood = false
        }

        Task { @MainActor in
            guard model.settingsScrollTarget == target else { return }
            let scrollAnchor = UnitPoint(x: 0.5, y: 0.085)
            if reduceMotion {
                proxy.scrollTo(target, anchor: scrollAnchor)
            } else {
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(target, anchor: scrollAnchor)
                }
            }
            model.settingsScrollTarget = nil
        }
    }

    // MARK: - Section 1: Capture & Screen Recording

    private var captureSection: some View {
        @Bindable var preferences = model.preferences

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Capture")

            MarkodeCard {
                MarkodeRow("Global shortcut") {
                    HStack(spacing: 10) {
                        ShortcutRecorder(shortcut: $preferences.hotkey)
                            .disabled(!preferences.hotkeyEnabled)
                            .opacity(preferences.hotkeyEnabled ? 1 : 0.45)

                        Toggle(isOn: $preferences.hotkeyEnabled) { EmptyView() }
                            .labelsHidden()
                            .toggleStyle(MarkodeSwitchStyle())
                            .accessibilityLabel(Text("Global shortcut"))
                    }
                }

                if model.hotkeyRegistrationFailed {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                        Text("This shortcut is taken. Pick another one.")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.statusWarning)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }

                MarkodeRow("Floating button") {
                    Toggle("", isOn: $preferences.floatingButtonEnabled)
                        .labelsHidden()
                        .toggleStyle(MarkodeSwitchStyle())
                        .accessibilityLabel(Text("Floating button"))
                }
            }
        }
    }

    // MARK: - Section 2: Permissions

    private var permissionsSection: some View {
        let isCollapsible = permissionsSatisfiedForCurrentTarget
        let isExpanded = showsExpandedPermissions

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Permissions")

            MarkodeCard {
                if isCollapsible {
                    Button {
                        withAnimation(disclosureAnimation) {
                            isPermissionsExpanded.toggle()
                        }
                    } label: {
                        permissionsSummaryContent(isCollapsible: true, isExpanded: isExpanded)
                            .background {
                                if isHoveringPermissionsHeader {
                                    ColophonTheme.overlay(0.024)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        guard isHoveringPermissionsHeader != hovering else { return }
                        withAnimation(hoverAnimation) {
                            isHoveringPermissionsHeader = hovering
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
                } else {
                    permissionsSummaryContent(isCollapsible: false, isExpanded: true)
                }

                if isExpanded {
                    ForEach(MarkodePermissionKind.allCases, id: \.self) { kind in
                        SettingsPermissionRow(
                            kind: kind,
                            isGranted: model.permissions.isGranted(kind),
                            onGrant: {
                                model.permissions.requestPermission(kind)
                            },
                            onOpenSystemSettings: {
                                model.permissions.openSystemSettings(for: kind)
                            }
                        )
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
    }

    private func permissionsSummaryContent(isCollapsible: Bool, isExpanded: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("System permissions")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                permissionsSummarySubtitle
                    .font(.system(size: 11.5))
                    .foregroundStyle(
                        isCollapsible ? Theme.inkSecondary : Theme.statusWarning
                    )
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isCollapsible {
                HStack(spacing: 6) {
                    Group {
                        if model.permissions.allGranted {
                            Text("All granted")
                        } else {
                            Text("Screen Recording granted")
                        }
                    }
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(
                        Theme.inkSecondary.opacity(isHoveringPermissionsHeader ? 0.94 : 0.80)
                    )

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(
                            isHoveringPermissionsHeader ? Theme.inkPrimary : Theme.inkTertiary
                        )
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 56)
    }

    @ViewBuilder
    private var permissionsSummarySubtitle: some View {
        if model.permissions.allGranted {
            Text("Screen Recording and Accessibility are enabled.")
        } else if permissionsSatisfiedForCurrentTarget {
            Text("Screen Recording is enabled. Accessibility is optional for Tivano.")
        } else if !model.permissions.screenRecordingGranted {
            Text("Screen Recording is required to capture and mark the screen.")
        } else {
            Text("Accessibility is needed to paste into \(model.preferences.selectedDeliveryTarget.displayName).")
        }
    }

    // MARK: - Section 3: Delivery

    private var deliverySection: some View {
        @Bindable var preferences = model.preferences

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Delivery")

            MarkodeCard {
                MarkodeRow("Draft language") {
                    MarkodeMenuPicker(
                        selection: $preferences.promptLanguage,
                        options: Array(PromptLanguageSetting.allCases),
                        label: \.displayName
                    )
                }
            }
        }
    }

    // MARK: - Section 4: Storage

    private func resetConfirmations() {
        pendingRetention = nil
        confirmDeleteBundles = false
    }

    private var retentionSelection: Binding<RetentionPeriod> {
        Binding {
            pendingRetention ?? model.preferences.retention
        } set: { period in
            resetConfirmations()
            if (period.interval ?? .infinity) < (model.preferences.retention.interval ?? .infinity) {
                // Pruning observes the saved preference. Keep it untouched until confirmation.
                pendingRetention = period
            } else {
                model.preferences.retention = period
            }
        }
    }

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Storage")

            MarkodeCard {
                MarkodeRow(
                    "Auto-discard",
                    subtitle: "Deletes staged marks, delivered marks and exported copies after the selected period."
                ) {
                    MarkodeMenuPicker(
                        selection: retentionSelection,
                        options: Array(RetentionPeriod.allCases),
                        label: \.displayName
                    )
                }

                MarkodeRow("Data folder") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.root])
                    }
                    .markodePill(.regular, role: .neutral)
                }

                exportedCopiesRow
            }
        }
        .alert(
            "Shorten the auto-discard period?",
            isPresented: Binding(
                get: { pendingRetention != nil },
                set: { if !$0 { pendingRetention = nil } }
            ),
            presenting: pendingRetention
        ) { period in
            Button("Cancel", role: .cancel) { pendingRetention = nil }
            Button("Confirm Delete", role: .destructive) {
                pendingRetention = nil
                model.preferences.retention = period
            }
        } message: { period in
            Text("Changing to \(period.displayName) will permanently delete older marks and exported copies, including staged marks.")
        }
    }

    private var exportedCopiesRow: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Exported copies")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                Text("Deleting these copies breaks links to screenshots in earlier drafts.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            if confirmDeleteBundles {
                Button("Cancel") {
                    withAnimation(confirmAnimation) { confirmDeleteBundles = false }
                }
                .markodePill(.compact, role: .neutral)

                Button("Confirm Delete") {
                    withAnimation(confirmAnimation) { confirmDeleteBundles = false }
                    Task { await model.deleteAllBundles() }
                }
                .markodePill(.compact, role: .dangerConfirm)
                .disabled(model.isSending)
            } else {
                Button("Delete Exported Copies") {
                    withAnimation(confirmAnimation) { confirmDeleteBundles = true }
                }
                .markodePill(.regular, role: .destructiveOnHover)
                .disabled(model.isSending)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
    }

    // MARK: - Section 5: About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("About")

            UpdatesSettingsSection()
        }
    }
}

// MARK: - Settings Permission Row

private struct SettingsPermissionRow: View {
    let kind: MarkodePermissionKind
    let isGranted: Bool
    let onGrant: () -> Void
    let onOpenSystemSettings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpenHovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.controlFill)

                Image(systemName: kind.systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isGranted ? Theme.inkPrimary.opacity(0.82) : Theme.inkSecondary)
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                Text(kind.rationale)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isGranted {
                HStack(spacing: 6) {
                    grantedPill

                    Button(action: onOpenSystemSettings) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isOpenHovering ? Theme.inkPrimary : Theme.inkTertiary)
                            .frame(width: 24, height: 24)
                            .background(
                                Circle()
                                    .fill(isOpenHovering ? Theme.controlHover : Color.clear)
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isOpenHovering = $0 }
                    .onDisappear { isOpenHovering = false }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isOpenHovering)
                    .help(String(localized: "Open in System Settings"))
                    .accessibilityLabel(Text("Open \(Text(kind.title)) in System Settings"))
                }
                .fixedSize()
            } else {
                Button("Grant", action: onGrant)
                    .markodePill(.compact, role: .neutral)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
    }

    private var grantedPill: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark")
                .font(.system(size: 9.5, weight: .semibold))
                .accessibilityHidden(true)

            Text("Granted")
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .fixedSize(horizontal: true, vertical: false)
        .background(Capsule(style: .continuous).fill(Theme.controlFill))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }
}

// MARK: - Whisper Back Button

private struct SettingsWhisperBackButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.10)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)

        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11.5, weight: .semibold))
                    .offset(x: !reduceMotion && isHovering ? -1 : 0)

                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isHovering ? Theme.inkPrimary : Theme.inkSecondary)
            .padding(.leading, 7)
            .padding(.trailing, 9)
            .frame(height: 30)
            .background {
                if isHovering {
                    shape.fill(Theme.controlFill)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(hoverAnimation, value: isHovering)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
    }
}
