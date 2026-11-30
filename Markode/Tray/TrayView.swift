import AppKit
import MarkodeCore
import SwiftUI

struct TrayView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<UUID> = []
    @State private var knownStagedIDs: Set<UUID> = []
    @State private var hasAppeared = false

    private var visibleFragments: [Fragment] {
        let base = model.preferences.showDelivered
            ? model.snapshot.fragments
            : model.snapshot.fragments(withStatus: .staged)
        return Array(base.reversed())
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
        @Bindable var preferences = model.preferences

        VStack(spacing: 0) {
            header(showDelivered: $preferences.showDelivered)
            Divider()

            if let notice = model.notice {
                noticeBanner(notice)
                Divider()
            }

            if visibleFragments.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(visibleFragments) { fragment in
                            FragmentRow(
                                fragment: fragment,
                                session: model.snapshot.session(fragment.sessionID),
                                isSelected: selectionBinding(for: fragment.id)
                            )
                        }
                    }
                    .padding(12)
                }
            }

            Divider()
            footer
        }
        .frame(minWidth: 380, minHeight: 420)
        .onAppear {
            syncInitialSelection()
        }
        .onChange(of: model.snapshot.fragments) { _, _ in
            reconcileSelection()
        }
        .onChange(of: model.preferences.showDelivered) { _, _ in
            selection.formIntersection(visibleIDSet)
        }
    }

    private func header(showDelivered: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Text("Tray")
                .font(.headline)

            Text("\(model.stagedCount)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())

            Spacer()

            Picker("Show", selection: showDelivered) {
                Text("Staged").tag(false)
                Text("All").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 132)

            Toggle(
                "Select All",
                isOn: Binding(
                    get: { allVisibleSelected },
                    set: { shouldSelectAll in
                        if shouldSelectAll {
                            selection.formUnion(visibleIDSet)
                        } else {
                            selection.subtract(visibleIDSet)
                        }
                    }
                )
            )
            .toggleStyle(.checkbox)
            .disabled(visibleFragments.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func noticeBanner(_ notice: Notice) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.isError ? Color.red : Color.accentColor)

            Text(notice.text)
                .font(.callout)
                .foregroundStyle(notice.isError ? Color.red : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.dismissNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Dismiss"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(notice.isError ? Color.red.opacity(0.1) : Color.accentColor.opacity(0.08))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "viewfinder")
                .font(.system(size: 32))
                .foregroundStyle(.tertiary)

            Text("Nothing marked yet")
                .font(.headline)

            Text("Press \(model.preferences.hotkey.displayString) or choose Mark Screen in the menu bar.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        let selectedIDs = selectedIDsInPoolOrder
        let selectedCount = selectedIDs.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)

                statusText
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    Task {
                        await model.refreshTivano()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Refresh Tivano status"))
            }

            HStack(spacing: 8) {
                Button("Send to Tivano (\(selectedCount))") {
                    Task {
                        await model.send(selectedIDs, via: .tivano)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedCount == 0 || model.isSending)

                Button("Copy as Text") {
                    Task {
                        await model.send(selectedIDs, via: .clipboard)
                    }
                }
                .disabled(selectedCount == 0 || model.isSending)

                Spacer()

                if model.isSending {
                    ProgressView()
                        .controlSize(.small)
                }

                Menu {
                    Button("Mark as Staged") {
                        Task {
                            await model.setStatus(selectedIDs, to: .staged)
                        }
                    }
                    Button("Mark as Delivered") {
                        Task {
                            await model.setStatus(selectedIDs, to: .delivered)
                        }
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        Task {
                            await model.delete(selectedIDs)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(selectedCount == 0 || model.isSending)
            }

            if let bundle = model.lastBundle {
                Button("Show Last Bundle in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([bundle.directory])
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(12)
        .background(.bar)
    }

    private var statusDotColor: Color {
        switch model.tivano {
        case .unknown:
            .gray
        case .notRunning, .unsupported:
            .orange
        case .ready:
            .green
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch model.tivano {
        case .unknown:
            Text("Checking Tivano…")
        case .notRunning:
            Text("Tivano isn't running. Send copies to the clipboard instead.")
        case .unsupported:
            Text("This Tivano can't receive drafts yet. Send copies to the clipboard instead.")
        case .ready(let edition):
            Text("Sends to \(edition.displayName) as a draft.")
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
