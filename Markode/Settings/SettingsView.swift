import AppKit
import MarkodeCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var hasScreenRecording = ScreenRecordingPermission.isGranted
    @State private var confirmDeleteDelivered = false
    @State private var confirmDeleteBundles = false

    var body: some View {
        VStack(spacing: 0) {
            topStrip

            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if showsPageTitle {
                        pageTitle
                    }
                    activeCategorySection
                }
                .frame(maxWidth: isWideColophonTab ? 680 : 640, alignment: .leading)
                .padding(.horizontal, isWideColophonTab ? 32 : 36)
                .padding(.top, model.selectedSettingsTab == .hushwood ? 0 : 5)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
            .animation(.easeOut(duration: 0.14), value: model.selectedSettingsTab)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .onAppear {
            hasScreenRecording = ScreenRecordingPermission.isGranted
        }
        .task {
            hasScreenRecording = ScreenRecordingPermission.isGranted
            await model.refreshTivano()
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                hasScreenRecording = ScreenRecordingPermission.isGranted
            }
        }
        .onChange(of: model.selectedSettingsTab) { _, _ in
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
                await model.refreshTivano()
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

    private var isWideColophonTab: Bool {
        model.selectedSettingsTab == .about || model.selectedSettingsTab == .hushwood
    }

    private var showsPageTitle: Bool {
        !isWideColophonTab
    }

    private var topStripHeight: CGFloat {
        switch model.selectedSettingsTab {
        case .hushwood:
            20
        case .about:
            44
        default:
            54
        }
    }

    private var topStrip: some View {
        WindowDragArea()
            .frame(maxWidth: .infinity)
            .frame(height: topStripHeight)
    }

    private var pageTitle: some View {
        Group {
            switch model.selectedSettingsTab {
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
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.leading, 2)
        .frame(height: 20, alignment: .leading)
    }

    @ViewBuilder
    private var activeCategorySection: some View {
        switch model.selectedSettingsTab {
        case .entry:
            entrySection
        case .permissions:
            permissionsSection
        case .delivery:
            deliverySection
        case .storage:
            storageSection
        case .about:
            UpdatesSettingsSection()
        case .hushwood:
            HushwoodStudioPage()
        }
    }

    private var entrySection: some View {
        @Bindable var preferences = model.preferences

        return MarkodeSection(footer: "The menu bar icon is always available.") {
            MarkodeRow("Global shortcut", showDivider: !model.hotkeyRegistrationFailed) {
                HStack(spacing: 10) {
                    ShortcutRecorder(shortcut: $preferences.hotkey)
                        .disabled(!preferences.hotkeyEnabled)
                        .opacity(preferences.hotkeyEnabled ? 1 : 0.45)

                    Toggle("", isOn: $preferences.hotkeyEnabled)
                        .labelsHidden()
                        .toggleStyle(MarkodeSwitchStyle())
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
            }
        }
    }

    private var permissionsSection: some View {
        MarkodeSection(
            footer: "If capture still fails after granting access, quit and reopen Markode."
        ) {
            MarkodeRow("Screen Recording", showDivider: true) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(hasScreenRecording ? Theme.statusReady : Theme.statusWarning)
                        .frame(width: 6, height: 6)

                    Group {
                        if hasScreenRecording {
                            Text("Granted")
                                .foregroundStyle(Theme.inkPrimary)
                        } else {
                            Text("Not Granted")
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    .font(.system(size: 12.5, weight: .medium))
                }
            }

            HStack(spacing: 8) {
                Button("Request Access") {
                    hasScreenRecording = ScreenRecordingPermission.request()
                }
                .markodePill(.regular, role: hasScreenRecording ? .neutral : .prominent)

                Button("Open System Settings") {
                    ScreenRecordingPermission.openSystemSettings()
                }
                .markodePill(.regular, role: .neutral)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var deliverySection: some View {
        @Bindable var preferences = model.preferences

        return MarkodeSection {
            MarkodeRow("Tivano", showDivider: true) {
                MarkodeMenuPicker(
                    selection: $preferences.tivanoTarget,
                    options: Array(TivanoTarget.allCases),
                    label: \.displayName
                )
            }

            MarkodeRow("Bring Tivano to the front after sending", showDivider: true) {
                Toggle("", isOn: $preferences.activateTivanoAfterSend)
                    .labelsHidden()
                    .toggleStyle(MarkodeSwitchStyle())
            }

            MarkodeRow("Draft language", showDivider: true) {
                MarkodeMenuPicker(
                    selection: $preferences.promptLanguage,
                    options: Array(PromptLanguageSetting.allCases),
                    label: \.displayName
                )
            }

            MarkodeRow("Status") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Theme.tivanoDotColor(for: model.tivano))
                        .frame(width: 6, height: 6)

                    Text(Theme.tivanoStatusLabel(for: model.tivano))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.inkSecondary)

                    MarkodeIconButton(
                        systemName: "arrow.clockwise",
                        size: 26,
                        help: String(localized: "Refresh Tivano status")
                    ) {
                        Task {
                            await model.refreshTivano()
                        }
                    }
                }
            }
        }
    }

    private var storageSection: some View {
        @Bindable var preferences = model.preferences

        return MarkodeSection {
            MarkodeRow("Data folder", showDivider: true) {
                HStack(spacing: 10) {
                    Text(model.store.root.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 240, alignment: .trailing)

                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.root])
                    }
                    .markodePill(.regular, role: .neutral)
                }
            }

            MarkodeRow(
                "Auto-discard",
                subtitle: "Applies to both staged and delivered marks, plus exported bundles.",
                showDivider: true
            ) {
                MarkodeMenuPicker(
                    selection: $preferences.retention,
                    options: Array(RetentionPeriod.allCases),
                    label: \.displayName
                )
            }

            destructiveRow(
                title: "Delete Delivered Items",
                showDivider: true,
                isConfirming: $confirmDeleteDelivered,
                isDisabled: model.deliveredCount == 0
            ) {
                Text("\(model.deliveredCount) delivered")
            } onConfirm: {
                Task {
                    await model.deleteDelivered()
                }
            }

            destructiveRow(
                title: "Delete Exported Bundles",
                showDivider: false,
                isConfirming: $confirmDeleteBundles,
                isDisabled: model.isSending
            ) {
                Text("Agents can no longer open screenshots that earlier drafts point to by path.")
            } onConfirm: {
                Task {
                    await model.deleteAllBundles()
                }
            }
        }
    }

    private func destructiveRow<Subtitle: View>(
        title: LocalizedStringKey,
        showDivider: Bool,
        isConfirming: Binding<Bool>,
        isDisabled: Bool,
        @ViewBuilder subtitle: () -> Subtitle,
        onConfirm: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13))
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
                            withAnimation(.snappy(duration: 0.16)) {
                                isConfirming.wrappedValue = false
                            }
                        }
                        .markodePill(.compact, role: .neutral)

                        Button("Confirm Delete") {
                            withAnimation(.snappy(duration: 0.16)) {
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
                        withAnimation(.snappy(duration: 0.16)) {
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
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if showDivider {
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 0.5)
                    .padding(.leading, 16)
            }
        }
    }
}
