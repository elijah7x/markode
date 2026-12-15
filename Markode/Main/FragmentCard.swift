import AppKit
import MarkodeCore
import SwiftUI

struct FragmentCard: View {
    @Environment(AppModel.self) private var model

    let fragment: Fragment
    let session: CaptureSession?
    let layout: WorkspaceLayout
    @Binding var isSelected: Bool
    let selectedCount: Int
    let onToggleStatus: () -> Void
    let onDeleteSelected: () -> Void

    @State private var thumbnail: SendableImage?
    @State private var thumbnailLoadTask: Task<Void, Never>?
    @State private var isEditingNote = false
    @State private var isCancellingEdit = false
    @State private var draftNote = ""
    @State private var isHovering = false
    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isSelectionButtonFocused: Bool

    private var cornerRadius: CGFloat {
        layout == .grid ? Theme.radiusCard : 12
    }

    var body: some View {
        Group {
            switch layout {
            case .grid:
                gridContent
            case .list:
                listContent
            }
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? Theme.cardSurface
                            : (isHovering ? Theme.cardHover : Theme.cardSurface)
                    )

                if isSelected {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Theme.accent.opacity(0.045))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onTapGesture {
                toggleSelection()
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Theme.accent
                        : (isHovering ? Theme.hairlineStrong : Theme.hairline),
                    lineWidth: isSelected ? 1.5 : 0.5
                )
                .allowsHitTesting(false)
        }
        .contextMenu {
            contextMenuItems
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .onAppear {
            startThumbnailLoad()
        }
        .onChange(of: fragment.id) { _, _ in
            thumbnailLoadTask?.cancel()
            thumbnailLoadTask = nil
            thumbnail = nil
            startThumbnailLoad()
        }
        .onDisappear {
            thumbnailLoadTask?.cancel()
            thumbnailLoadTask = nil
            thumbnail = nil
        }
    }

    private var gridContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            thumbnailView

            noteArea

            metadataFooter
        }
        .padding(10)
    }

    private var listContent: some View {
        HStack(spacing: 10) {
            compactThumbnailView
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .onTapGesture {
                    toggleSelection()
                }

            numberBadge
                .onTapGesture {
                    toggleSelection()
                }

            listNoteArea
                .frame(maxWidth: .infinity, alignment: .leading)

            if !isEditingNote {
                MarkodeIconButton(
                    systemName: "pencil",
                    size: 24,
                    isActive: false,
                    help: String(localized: "Edit Note")
                ) {
                    beginNoteEdit()
                }
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
            }

            if let appName = cleanAppName {
                Text(appName)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 120, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleSelection()
                    }
            }

            Text(formattedTimestamp)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .layoutPriority(1)
                .contentShape(Rectangle())
                .onTapGesture {
                    toggleSelection()
                }

            selectionToggleButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minHeight: 54)
    }

    private var numberBadge: some View {
        Text("#\(fragment.number)")
            .font(.system(size: 11, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Theme.badgeFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
    }

    private var thumbnailView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                .fill(Theme.wellSurface)

            if let thumbnail {
                Image(decorative: thumbnail.cgImage, scale: 2.0, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(6)
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(Theme.inkTertiary)
            }
        }
        .frame(height: 124)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            numberBadge
                .padding(8)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            selectionToggleButton
                .padding(8)
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous))
        .onTapGesture {
            toggleSelection()
        }
    }

    private var compactThumbnailView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.wellSurface)

            if let thumbnail {
                Image(decorative: thumbnail.cgImage, scale: 2.0, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(3)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkTertiary)
            }
        }
        .frame(width: 68, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private var selectionToggleButton: some View {
        Toggle("Select #\(fragment.number)", isOn: $isSelected)
            .labelsHidden()
            .toggleStyle(
                CardSelectionToggleStyle(
                    isCardHovered: isHovering,
                    isFocused: isSelectionButtonFocused
                )
            )
            .focused($isSelectionButtonFocused)
            .disabled(isEditingNote)
            .accessibilityLabel(Text("Select #\(fragment.number)"))
    }

    private var inlineNoteEditor: some View {
        TextField("Note", text: $draftNote, axis: .vertical)
            .lineLimit(layout == .grid ? 2...8 : 1...4)
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.inkPrimary)
            .focused($isNoteFieldFocused)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                    .fill(Theme.controlFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .onAppear {
                isCancellingEdit = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(30))
                    if isEditingNote && !isCancellingEdit {
                        isNoteFieldFocused = true
                    }
                }
            }
            .onKeyPress(keys: [.return], phases: .down) { keyPress in
                if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                   textView.hasMarkedText() {
                    return .ignored
                }
                if keyPress.modifiers.contains(.shift) {
                    return .ignored
                }
                commitNoteEdit()
                return .handled
            }
            .onSubmit {
                commitNoteEdit()
            }
            .onExitCommand {
                cancelNoteEdit()
            }
            .onChange(of: isNoteFieldFocused) { oldFocused, focused in
                if oldFocused && !focused && isEditingNote && !isCancellingEdit {
                    commitNoteEdit()
                }
            }
    }

    @ViewBuilder
    private var noteArea: some View {
        if isEditingNote {
            inlineNoteEditor
        } else {
            let trimmedNote = fragment.note.trimmingCharacters(in: .whitespacesAndNewlines)
            HStack(alignment: .top, spacing: 6) {
                Group {
                    if trimmedNote.isEmpty {
                        Text("Add note…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.inkTertiary)
                    } else {
                        Text(trimmedNote)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                    }
                }
                .lineLimit(4)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .topLeading)
                .help(trimmedNote)
                .contentShape(Rectangle())
                .onTapGesture {
                    if trimmedNote.isEmpty {
                        beginNoteEdit()
                    } else {
                        toggleSelection()
                    }
                }

                MarkodeIconButton(
                    systemName: "pencil",
                    size: 24,
                    isActive: false,
                    help: String(localized: "Edit Note")
                ) {
                    beginNoteEdit()
                }
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
            }
        }
    }

    @ViewBuilder
    private var listNoteArea: some View {
        if isEditingNote {
            inlineNoteEditor
        } else {
            let trimmedNote = fragment.note.trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(alignment: .leading, spacing: 2) {
                if !trimmedNote.isEmpty {
                    Text(trimmedNote)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let subtitle = listSecondarySubtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                } else if let fallback = listFallbackSubtitle {
                    Text(fallback)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                toggleSelection()
            }
        }
    }

    private var metadataFooter: some View {
        HStack(spacing: 5) {
            if let sourceLabel {
                Text(sourceLabel)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("·")
                    .foregroundStyle(Theme.inkTertiary)
            }

            Text(formattedTimestamp)
                .monospacedDigit()
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5))
        .contentShape(Rectangle())
        .onTapGesture {
            toggleSelection()
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Button("Edit Note") {
            beginNoteEdit()
        }

        if fragment.status == .staged {
            Button("Mark as Delivered") {
                onToggleStatus()
            }
            .disabled(model.isSending)
        } else {
            Button("Mark as Staged") {
                onToggleStatus()
            }
            .disabled(model.isSending)
        }

        Divider()

        Button("Delete", role: .destructive) {
            let id = fragment.id
            Task {
                await model.delete([id])
            }
        }
        .disabled(model.isSending)

        if isSelected && selectedCount > 1 {
            Button("Delete \(selectedCount) Selected", role: .destructive) {
                onDeleteSelected()
            }
            .disabled(model.isSending)
        }
    }

    private var cleanAppName: String? {
        let value = (fragment.window?.appName ?? session?.frontmostApp?.name)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    private var cleanWindowTitle: String? {
        let value = fragment.window?.title?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private var listSecondarySubtitle: String? {
        if let title = cleanWindowTitle, title != cleanAppName {
            return title
        }
        return nil
    }

    private var listFallbackSubtitle: String? {
        if let title = cleanWindowTitle, title != cleanAppName {
            return title
        }
        if let region = fragment.region {
            return region.rawValue
        }
        return cleanAppName
    }

    private var sourceLabel: String? {
        switch (cleanAppName, cleanWindowTitle) {
        case let (app?, title?) where app != title:
            return "\(app) — \(title)"
        case let (app?, _):
            return app
        case let (_, title?):
            return title
        case (nil, nil):
            return nil
        }
    }

    private var displayDate: Date {
        fragment.status == .delivered ? (fragment.deliveredAt ?? fragment.createdAt) : fragment.createdAt
    }

    private var formattedTimestamp: String {
        let date = displayDate
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(Date.FormatStyle().month(.abbreviated).day().hour().minute())
        }
        return date.formatted(Date.FormatStyle().year().month(.abbreviated).day())
    }

    private func startThumbnailLoad() {
        thumbnailLoadTask?.cancel()
        let id = fragment.id
        let url = model.store.cropURL(for: id)
        thumbnailLoadTask = Task {
            for attempt in 0..<3 {
                guard !Task.isCancelled else { return }
                switch await ThumbnailLoader.shared.thumbnail(for: id, url: url) {
                case .loaded(let loaded):
                    guard !Task.isCancelled else { return }
                    thumbnail = loaded
                    return
                case .failed:
                    return
                case .canceled:
                    guard !Task.isCancelled, attempt < 2 else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }
    }

    private func toggleSelection() {
        guard !isEditingNote else { return }
        isSelected.toggle()
    }

    private func beginNoteEdit() {
        isCancellingEdit = false
        draftNote = fragment.note
        isEditingNote = true
    }

    private func cancelNoteEdit() {
        isCancellingEdit = true
        isEditingNote = false
        isNoteFieldFocused = false
        draftNote = fragment.note
    }

    private func commitNoteEdit() {
        guard isEditingNote else { return }
        let trimmed = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingNote = false
        isNoteFieldFocused = false
        guard trimmed != fragment.note else {
            return
        }
        Task {
            await model.updateNote(fragment.id, note: trimmed)
        }
    }
}

private struct CardSelectionToggleStyle: ToggleStyle {
    let isCardHovered: Bool
    let isFocused: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack {
                if configuration.isOn {
                    Circle()
                        .fill(Theme.accent)
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                } else {
                    Circle()
                        .fill(Theme.cardSurface.opacity(0.9))
                    Circle()
                        .strokeBorder(Theme.hairlineStrong, lineWidth: 1)
                }
            }
            .frame(width: 20, height: 20)
            .overlay {
                if isFocused {
                    Circle()
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .padding(-2)
                }
            }
            .shadow(color: .black.opacity(configuration.isOn ? 0.14 : 0.06), radius: 2, y: 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(configuration.isOn || isCardHovered || isFocused ? 1 : 0)
        .accessibilityValue(Text(configuration.isOn ? "1" : "0"))
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
