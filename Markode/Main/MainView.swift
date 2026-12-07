import AppKit
import MarkodeCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    let onStartCapture: () -> Void

    @State private var selectedStatus: FragmentStatus = .staged
    @State private var selection: Set<UUID> = []
    @State private var knownStagedIDs: Set<UUID> = []
    @State private var hasAppeared = false
    @State private var confirmDeleteSelection = false
    @State private var idsPendingDelete: [UUID] = []
    @State private var isHoveringActions = false

    private var visibleFragments: [Fragment] {
        Array(model.snapshot.fragments(withStatus: selectedStatus).reversed())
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

    var body: some View {
        HStack(spacing: 0) {
            MainSidebar(
                selectedStatus: $selectedStatus,
                onStartCapture: onStartCapture
            )
            .frame(width: Theme.sidebarWidth)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusTray, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: Theme.radiusTray, style: .continuous)
                    .fill(Theme.traySurface)
                    .shadow(color: .black.opacity(0.06), radius: 12, y: 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusTray, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .padding(.leading, Theme.trayInset)
            .padding(.top, Theme.trayInset)
            .padding(.bottom, Theme.trayInset)

            ZStack {
                workspaceDetail
                    .opacity(model.isShowingSettings ? 0 : 1)
                    .allowsHitTesting(!model.isShowingSettings)
                    .accessibilityHidden(model.isShowingSettings)

                if model.isShowingSettings {
                    SettingsView()
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if let notice = model.notice {
                    noticePill(notice)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.14), value: model.isShowingSettings)
            .animation(.snappy(duration: 0.2), value: model.notice)
        }
        .ignoresSafeArea()
        .background(Theme.canvas.ignoresSafeArea())
        .frame(minWidth: 780, minHeight: 520)
        .onAppear {
            syncInitialSelection()
            Task {
                await model.refreshTivano()
            }
        }
        .onChange(of: model.snapshot.fragments) { _, _ in
            reconcileSelection()
        }
        .onChange(of: selectedStatus) { _, _ in
            selection.formIntersection(visibleIDSet)
        }
        .confirmationDialog(
            "Delete \(idsPendingDelete.count) selected marks?",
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
            Text("This removes the selected marks and their saved screenshots from Markode.")
        }
    }

    private var workspaceDetail: some View {
        VStack(spacing: 0) {
            workspaceHeader

            if visibleFragments.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 248), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(visibleFragments) { fragment in
                            FragmentCard(
                                fragment: fragment,
                                session: model.snapshot.session(fragment.sessionID),
                                isSelected: selectionBinding(for: fragment.id)
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .mask(topEdgeFadeMask)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var workspaceHeader: some View {
        let selectedIDs = selectedIDsInPoolOrder
        let selectedCount = selectedIDs.count
        let actionsDisabled = model.isSending || (selectedCount == 0 && model.lastBundle == nil)

        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Group {
                    if selectedStatus == .staged {
                        Text("Staged")
                    } else {
                        Text("Delivered")
                    }
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary)

                if !visibleFragments.isEmpty {
                    Text("\(selectedCount) selected")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)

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
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Button {
                    Task {
                        await model.send(selectedIDs, via: .tivano)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if model.isSending {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                        }

                        Text("Send to Tivano (\(selectedCount))")
                            .monospacedDigit()
                    }
                }
                .markodePill(.topBar, role: .prominent)
                .disabled(selectedCount == 0 || model.isSending)

                Button("Copy as Text") {
                    Task {
                        await model.send(selectedIDs, via: .clipboard)
                    }
                }
                .markodePill(.topBar, role: .neutral)
                .disabled(selectedCount == 0 || model.isSending)

                Menu {
                    Button("Mark as Staged") {
                        Task {
                            await model.setStatus(selectedIDs, to: .staged)
                        }
                    }
                    .disabled(selectedCount == 0 || model.isSending)

                    Button("Mark as Delivered") {
                        Task {
                            await model.setStatus(selectedIDs, to: .delivered)
                        }
                    }
                    .disabled(selectedCount == 0 || model.isSending)

                    Divider()

                    Button("Show Last Bundle in Finder") {
                        if let bundle = model.lastBundle {
                            NSWorkspace.shared.activateFileViewerSelecting([bundle.directory])
                        }
                    }
                    .disabled(model.lastBundle == nil)

                    Divider()

                    Button("Delete", role: .destructive) {
                        idsPendingDelete = selectedIDs
                        confirmDeleteSelection = true
                    }
                    .disabled(selectedCount == 0 || model.isSending)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary)
                        .frame(width: 32, height: 32)
                        .background(
                            Circle()
                                .fill(isHoveringActions && !actionsDisabled ? Theme.controlHover : Theme.controlFill)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        )
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(actionsDisabled)
                .opacity(actionsDisabled ? 0.45 : 1)
                .onHover { hovering in
                    isHoveringActions = hovering
                }
                .animation(.easeOut(duration: 0.12), value: isHoveringActions)
                .help(String(localized: "Actions"))
                .accessibilityLabel(Text("Actions"))

                MarkodeIconButton(
                    systemName: "gearshape",
                    size: 32,
                    isActive: false,
                    help: String(localized: "Settings…")
                ) {
                    withAnimation(.easeOut(duration: 0.14)) {
                        model.openSettings()
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if model.hasAvailableUpdate {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 6, height: 6)
                            .padding(5)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .frame(height: 52)
        .background(WindowDragArea())
    }

    private var topEdgeFadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.clear, .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 12)

            Rectangle()
                .fill(.black)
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
                    if model.preferences.hotkeyEnabled {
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
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(notice.isError ? Theme.danger : Theme.statusReady)

            Text(notice.text)
                .font(.system(size: 12.5))
                .foregroundStyle(notice.isError ? Theme.danger : Theme.inkPrimary)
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
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(notice.isError ? Theme.dangerSoft : Theme.cardSurface)
                .shadow(color: .black.opacity(0.10), radius: 14, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    notice.isError ? Theme.danger.opacity(0.3) : Theme.hairlineStrong,
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }

    private func selectionBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { selection.contains(id) },
            set: { isSelected in
                if isSelected {
                    selection.insert(id)
                } else {
                    selection.remove(id)
                }
            }
        )
    }

    private func syncInitialSelection() {
        let stagedIDs = Set(model.snapshot.fragments(withStatus: .staged).map(\.id))
        if !hasAppeared {
            selection = stagedIDs.intersection(visibleIDSet)
            knownStagedIDs = stagedIDs
            hasAppeared = true
        } else {
            reconcileSelection()
        }
    }

    private func reconcileSelection() {
        let currentStaged = Set(model.snapshot.fragments(withStatus: .staged).map(\.id))
        let newlyStaged = currentStaged.subtracting(knownStagedIDs)
        knownStagedIDs = currentStaged

        selection.formIntersection(visibleIDSet)
        selection.formUnion(newlyStaged.intersection(visibleIDSet))
    }
}
