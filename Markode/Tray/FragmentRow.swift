import MarkodeCore
import SwiftUI

struct FragmentRow: View {
    @Environment(AppModel.self) private var model

    let fragment: Fragment
    let session: CaptureSession?
    @Binding var isSelected: Bool

    @State private var thumbnail: SendableImage?
    @State private var isEditingNote = false
    @State private var draftNote = ""
    @State private var isHovering = false
    @FocusState private var isNoteFieldFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("Select #\(fragment.number)", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .padding(.top, 2)

            thumbnailView

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("#\(fragment.number)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.red)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.red.opacity(0.14), in: Capsule())

                    if isEditingNote {
                        TextField("Note", text: $draftNote)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout)
                            .focused($isNoteFieldFocused)
                            .onAppear {
                                DispatchQueue.main.async {
                                    isNoteFieldFocused = true
                                }
                            }
                            .onSubmit {
                                commitNoteEdit()
                            }
                            .onChange(of: isNoteFieldFocused) { _, focused in
                                if !focused && isEditingNote {
                                    commitNoteEdit()
                                }
                            }
                    } else {
                        Text(fragment.note)
                            .font(.callout.weight(.medium))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                draftNote = fragment.note
                                isEditingNote = true
                            }
                    }
                }

                if !captionText.isEmpty {
                    Text(captionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(fragment.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    if fragment.status == .delivered {
                        Text("Sent")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(role: .destructive) {
                Task {
                    await model.delete([fragment.id])
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .opacity(isHovering ? 1 : 0)
            .help(String(localized: "Delete"))
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.05))
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .task(id: fragment.id) {
            let url = model.store.cropURL(for: fragment.id)
            let loaded = await Task.detached(priority: .utility) { () -> SendableImage? in
                guard let cg = ImageRendering.loadImage(at: url) else {
                    return nil
                }
                return SendableImage(cgImage: cg)
            }.value
            thumbnail = loaded
        }
    }

    private var thumbnailView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary)

            if let thumbnail {
                Image(decorative: thumbnail.cgImage, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: 72, height: 48)
    }

    private var captionText: String {
        var parts: [String] = []
        if let appName = fragment.window?.appName ?? session?.frontmostApp?.name, !appName.isEmpty {
            parts.append(appName)
        }
        if let title = fragment.window?.title, !title.isEmpty {
            parts.append(title)
        }
        if let region = fragment.region {
            parts.append(Self.localizedRegion(region))
        }
        return parts.joined(separator: " · ")
    }

    private func commitNoteEdit() {
        let trimmed = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingNote = false
        guard !trimmed.isEmpty, trimmed != fragment.note else {
            return
        }
        Task {
            await model.updateNote(fragment.id, note: trimmed)
        }
    }

    private static func localizedRegion(_ region: RegionHint) -> String {
        switch region {
        case .topLeft:
            String(localized: "top-left")
        case .top:
            String(localized: "top")
        case .topRight:
            String(localized: "top-right")
        case .left:
            String(localized: "left")
        case .center:
            String(localized: "center")
        case .right:
            String(localized: "right")
        case .bottomLeft:
            String(localized: "bottom-left")
        case .bottom:
            String(localized: "bottom")
        case .bottomRight:
            String(localized: "bottom-right")
        }
    }
}
