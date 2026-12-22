import AppKit
import MarkodeCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPermissionsExpanded = false
    @State private var isHoveringPermissionsHeader = false
    @State private var isDeliveryExpanded = false
    @State private var isStorageMaintenanceExpanded = false
    @State private var confirmDeleteDelivered = false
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
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if model.isShowingHushwood {
                        hushwoodColumn
                    } else {
                        settingsColumn
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                model.permissions.refreshStatuses()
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
                    confirmDeleteDelivered = false
                    confirmDeleteBundles = false
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            WindowDragArea()
                .frame(maxWidth: .infinity)
                .frame(height: 44)
        }
        .background(Theme.canvas)
        .task {
            model.permissions.refreshStatuses()
            await model.refreshTargets()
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
            confirmDeleteDelivered = false
            confirmDeleteBundles = false
        }
        .onChange(of: model.deliveredCount) { _, count in
            if count == 0 {
                confirmDeleteDelivered = false
            }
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
        .onChange(of: model.preferences.tivanoTarget) { _, _ in
            Task {
                await model.refreshTargets()
            }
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

    private var hushwoodColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                SettingsWhisperBackButton(title: "Settings") {
                    if reduceMotion {
                        model.isShowingHushwood = false
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            model.isShowingHushwood = false
                        }
                    }
                }

                Spacer(minLength: 0)
            }

            HushwoodStudioPage()
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.horizontal, 36)
        .padding(.top, 52)
        .padding(.bottom, 64)
    }

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 32) {
            headerRow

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
        .frame(maxWidth: 580, alignment: .leading)
        .padding(.horizontal, 36)
        .padding(.top, 52)
        .padding(.bottom, 64)
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsWhisperBackButton(title: "Back") {
                if reduceMotion {
                    model.closeSettings()
                } else {
                    withAnimation(.easeOut(duration: 0.14)) {
                        model.closeSettings()
                    }
                }
            }

            Spacer(minLength: 12)

            SettingsHushwoodHeaderButton {
                if reduceMotion {
                    model.isShowingHushwood = true
                } else {
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.isShowingHushwood = true
                    }
                }
            }
        }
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

            MarkodeSection(footer: "The menu bar icon is always available.") {
                MarkodeRow("Global shortcut", showDivider: !model.hotkeyRegistrationFailed) {
                    HStack(spacing: 10) {
                        ShortcutRecorder(shortcut: $preferences.hotkey)
                            .disabled(!preferences.hotkeyEnabled)
                            .opacity(preferences.hotkeyEnabled ? 1 : 0.45)

                        Toggle("", isOn: $preferences.hotkeyEnabled)
                            .labelsHidden()
                            .toggleStyle(MarkodeSwitchStyle())
                            .accessibilityLabel(Text("Global shortcut"))
                    }
                }

                if model.hotkeyRegistrationFailed {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                            Text("This shortcut is taken. Pick another one.")
                                .font(.system(size: 11.5, weight: .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Theme.statusWarning)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, 12)

                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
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
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(height: 0.5)
                            .padding(.leading, 16)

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
        let targetSummary = preferences.selectedDeliveryTarget.isTivano
            ? preferences.tivanoTarget.displayName
            : preferences.selectedDeliveryTarget.displayName
        let summary = "\(preferences.promptLanguage.displayName) · \(targetSummary)"

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Delivery")

            ColophonMistDisclosureTray(
                title: String(localized: "Delivery preferences"),
                summary: summary,
                isExpanded: isDeliveryExpanded
            ) {
                withAnimation(disclosureAnimation) {
                    isDeliveryExpanded.toggle()
                }
            } content: {
                VStack(alignment: .leading, spacing: 14) {
                    disclosureControlRow("Draft language") {
                        MarkodeMenuPicker(
                            selection: $preferences.promptLanguage,
                            options: Array(PromptLanguageSetting.allCases),
                            label: \.displayName
                        )
                    }

                    disclosureControlRow("Bring Tivano to the front after sending") {
                        Toggle("", isOn: $preferences.activateTivanoAfterSend)
                            .labelsHidden()
                            .toggleStyle(MarkodeSwitchStyle())
                            .accessibilityLabel(Text("Bring Tivano to the front after sending"))
                    }

                    disclosureControlRow("Tivano edition") {
                        MarkodeMenuPicker(
                            selection: $preferences.tivanoTarget,
                            options: Array(TivanoTarget.allCases),
                            label: \.displayName
                        )
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Section 4: Storage

    private var storageSection: some View {
        @Bindable var preferences = model.preferences
        let maintenanceSummary = model.deliveredCount > 0
            ? String(localized: "\(model.deliveredCount) delivered")
            : String(localized: "Data folder & cleanup")

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Storage")

            MarkodeCard {
                MarkodeRow(
                    "Auto-discard",
                    subtitle: "Applies to both staged and delivered marks, plus exported bundles."
                ) {
                    MarkodeMenuPicker(
                        selection: $preferences.retention,
                        options: Array(RetentionPeriod.allCases),
                        label: \.displayName
                    )
                }
            }

            ColophonMistDisclosureTray(
                title: String(localized: "Storage maintenance"),
                summary: maintenanceSummary,
                isExpanded: isStorageMaintenanceExpanded
            ) {
                let collapsing = isStorageMaintenanceExpanded
                withAnimation(disclosureAnimation) {
                    isStorageMaintenanceExpanded.toggle()
                }
                if collapsing {
                    confirmDeleteDelivered = false
                    confirmDeleteBundles = false
                }
            } content: {
                VStack(alignment: .leading, spacing: 16) {
                    disclosureDestructiveRow(
                        title: "Delete Delivered Items",
                        isConfirming: $confirmDeleteDelivered,
                        isDisabled: model.deliveredCount == 0
                    ) {
                        Text("\(model.deliveredCount) delivered")
                            .monospacedDigit()
                    } onConfirm: {
                        Task {
                            await model.deleteDelivered()
                        }
                    }

                    disclosureDestructiveRow(
                        title: "Delete Exported Bundles",
                        isConfirming: $confirmDeleteBundles,
                        isDisabled: model.isSending
                    ) {
                        Text("Agents can no longer open screenshots that earlier drafts point to by path.")
                    } onConfirm: {
                        Task {
                            await model.deleteAllBundles()
                        }
                    }

                    disclosureControlRow("Data folder") {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.store.root])
                        }
                        .markodePill(.regular, role: .neutral)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Section 5: About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("About")

            UpdatesSettingsSection()
        }
    }

    // MARK: - Shared Disclosure Row Helpers

    private func disclosureControlRow<Trailing: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.inkPrimary)

            Spacer(minLength: 12)

            trailing()
        }
        .frame(minHeight: 30)
    }

    private func disclosureDestructiveRow<Subtitle: View>(
        title: LocalizedStringKey,
        isConfirming: Binding<Bool>,
        isDisabled: Bool,
        @ViewBuilder subtitle: () -> Subtitle,
        onConfirm: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                subtitle()
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            if isConfirming.wrappedValue {
                HStack(spacing: 6) {
                    Button("Cancel") {
                        withAnimation(confirmAnimation) {
                            isConfirming.wrappedValue = false
                        }
                    }
                    .markodePill(.compact, role: .neutral)

                    Button("Confirm Delete") {
                        withAnimation(confirmAnimation) {
                            isConfirming.wrappedValue = false
                        }
                        onConfirm()
                    }
                    .markodePill(.compact, role: .dangerConfirm)
                    .disabled(isDisabled)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            } else {
                Button(title) {
                    withAnimation(confirmAnimation) {
                        confirmDeleteDelivered = false
                        confirmDeleteBundles = false
                        isConfirming.wrappedValue = true
                    }
                }
                .markodePill(.regular, role: .destructiveOnHover)
                .disabled(isDisabled)
                .transition(.opacity)
            }
        }
        .frame(minHeight: 36)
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
