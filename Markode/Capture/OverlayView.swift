import SwiftUI

struct OverlayView: View {
    @Bindable var state: OverlayState
    let onSave: () -> Void
    let onCancelDraft: () -> Void
    let onFinish: () -> Void

    @State private var liveDragRect: CGRect?
    @FocusState private var isNoteFocused: Bool

    private static let markRed = Color(red: 1.0, green: 0x3B / 255.0, blue: 0x30 / 255.0)
    private static let cardWidth: CGFloat = 320
    private static let cardEstimatedHeight: CGFloat = 120
    private static let screenMargin: CGFloat = 12
    private static let cardGap: CGFloat = 8

    private var canvasSize: CGSize {
        state.frame.screenFrame.size
    }

    private var isInteractionLocked: Bool {
        state.draftRect != nil || state.isSaving
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(
                decorative: state.frame.image.cgImage,
                scale: CGFloat(state.frame.session.scale),
                orientation: .up
            )
            .resizable()
            .frame(width: canvasSize.width, height: canvasSize.height)

            Color.black.opacity(0.12)
                .frame(width: canvasSize.width, height: canvasSize.height)

            Color.clear
                .frame(width: canvasSize.width, height: canvasSize.height)
                .contentShape(Rectangle())
                .pointerStyle(isInteractionLocked ? nil : .rectSelection)
                .gesture(dragGesture)

            ForEach(state.committed) { mark in
                committedMarkView(mark)
                    .allowsHitTesting(false)
            }

            if let rect = liveDragRect ?? state.draftRect {
                Rectangle()
                    .stroke(
                        Self.markRed,
                        style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                    )
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
            }

            hintBar
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.top, 36)
                .allowsHitTesting(false)

            if let draftRect = state.draftRect {
                noteEditorCard(for: draftRect)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .ignoresSafeArea()
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .onChanged { value in
                guard !isInteractionLocked else { return }
                liveDragRect = normalizedRect(from: value.startLocation, to: value.location)
            }
            .onEnded { value in
                guard !isInteractionLocked else {
                    liveDragRect = nil
                    return
                }
                let rect = normalizedRect(from: value.startLocation, to: value.location)
                liveDragRect = nil
                if rect.width >= 8, rect.height >= 8 {
                    state.note = ""
                    state.error = nil
                    state.draftRect = rect
                }
            }
    }

    private func normalizedRect(from start: CGPoint, to current: CGPoint) -> CGRect {
        let clampedStart = CGPoint(
            x: min(max(0, start.x), canvasSize.width),
            y: min(max(0, start.y), canvasSize.height)
        )
        let clampedCurrent = CGPoint(
            x: min(max(0, current.x), canvasSize.width),
            y: min(max(0, current.y), canvasSize.height)
        )
        return CGRect(
            x: min(clampedStart.x, clampedCurrent.x),
            y: min(clampedStart.y, clampedCurrent.y),
            width: abs(clampedCurrent.x - clampedStart.x),
            height: abs(clampedCurrent.y - clampedStart.y)
        )
    }

    @ViewBuilder
    private func committedMarkView(_ mark: CommittedMark) -> some View {
        let rect = mark.rectInPoints
        let badgeY = rect.minY >= 24 ? rect.minY - 22 : rect.minY + 4

        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Self.markRed, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)

            Text("#\(mark.number)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Self.markRed, in: Capsule())
                .offset(x: rect.minX, y: badgeY)
        }
    }

    private var hintBar: some View {
        HStack(spacing: 8) {
            Text("Drag to mark · Return to save · Esc to finish")
            if !state.committed.isEmpty {
                Text("·")
                    .foregroundStyle(.secondary)
                Text("\(state.committed.count) marked")
                    .fontWeight(.semibold)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.thickMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
    }

    private func noteEditorCard(for draftRect: CGRect) -> some View {
        let maxX = max(Self.screenMargin, canvasSize.width - Self.cardWidth - Self.screenMargin)
        let cardX = min(max(draftRect.minX, Self.screenMargin), maxX)

        let belowY = draftRect.maxY + Self.cardGap
        let fitsBelow = belowY + Self.cardEstimatedHeight <= canvasSize.height - Self.screenMargin
        let aboveY = max(Self.screenMargin, draftRect.minY - Self.cardGap - Self.cardEstimatedHeight)
        let cardY = fitsBelow ? belowY : aboveY

        let trimmedNote = state.note.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 8) {
            TextField("What should change here?", text: $state.note)
                .textFieldStyle(.roundedBorder)
                .focused($isNoteFocused)
                .disabled(state.isSaving)
                .onAppear {
                    DispatchQueue.main.async {
                        isNoteFocused = true
                    }
                }
                .onSubmit {
                    if !trimmedNote.isEmpty {
                        onSave()
                    }
                }

            if let error = state.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if state.isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel") {
                    onCancelDraft()
                }
                .disabled(state.isSaving)

                Button("Save") {
                    onSave()
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.isSaving || trimmedNote.isEmpty)
            }
        }
        .padding(10)
        .frame(width: Self.cardWidth)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .offset(x: cardX, y: cardY)
    }
}
