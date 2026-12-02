import AppKit
import MarkodeCore
import SwiftUI

struct FragmentCard: View {
    @Environment(AppModel.self) private var model

    let fragment: Fragment
    let session: CaptureSession?
    @Binding var isSelected: Bool

    @State private var thumbnail: SendableImage?
    @State private var isEditingNote = false
    @State private var isCancellingEdit = false
    @State private var draftNote = ""
    @State private var isHovering = false
    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isSelectionButtonFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            thumbnailView

            noteArea

            metadataFooter
        }
        .padding(10)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .fill(
                        isSelected
                            ? Theme.cardSurface
                            : (isHovering ? Theme.cardHover : Theme.cardSurface)
                    )

                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                        .fill(Theme.accent.opacity(0.045))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
            .onTapGesture {
                toggleSelection()
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Theme.accent
                        : (isHovering ? Theme.hairlineStrong : Theme.hairline),
                    lineWidth: isSelected ? 1.5 : 0.5
                )
                .allowsHitTesting(false)
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .task(id: fragment.id) {
            let url = model.store.cropURL(for: fragment.id)
            thumbnail = await ThumbnailLoader.shared.thumbnail(for: fragment.id, url: url)
        }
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
        .frame(height: 156)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            Text("#\(fragment.number)")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Theme.markCoral, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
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

    @ViewBuilder
    private var noteArea: some View {
        if isEditingNote {
            TextField("Note", text: $draftNote)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.inkPrimary)
                .focused($isNoteFieldFocused)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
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
                        isNoteFieldFocused = true
                    }
                }
                .onSubmit {
                    commitNoteEdit()
                }
                .onExitCommand {
                    cancelNoteEdit()
                }
                .onChange(of: isNoteFieldFocused) { _, focused in
                    if !focused && isEditingNote && !isCancellingEdit {
                        commitNoteEdit()
                    }
                }
        } else {
            HStack(alignment: .top, spacing: 6) {
                Text(fragment.note)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleSelection()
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
            }
        }
    }

    private var metadataFooter: some View {
        HStack(spacing: 5) {
            if let sourceLabel {
                Text(sourceLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("·")
            }

            Text(fragment.createdAt, style: .relative)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.inkSecondary)
        .contentShape(Rectangle())
        .onTapGesture {
            toggleSelection()
        }
    }

    private var sourceLabel: String? {
        let appName = (fragment.window?.appName ?? session?.frontmostApp?.name)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTitle = fragment.window?.title?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let cleanApp = (appName?.isEmpty == false) ? appName : nil
        let cleanTitle = (windowTitle?.isEmpty == false) ? windowTitle : nil

        switch (cleanApp, cleanTitle) {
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
        guard !trimmed.isEmpty, trimmed != fragment.note else {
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
