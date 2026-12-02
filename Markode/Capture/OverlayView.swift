import SwiftUI

struct OverlayView: View {
    @Bindable var state: OverlayState
    let onSave: () -> Void
    let onCancelDraft: () -> Void
    let onFinish: () -> Void

    @State private var liveDragRect: CGRect?
    @State private var isHoveringDone = false
    @FocusState private var isNoteFocused: Bool

    private static let cardWidth: CGFloat = 340
    private static let cardEstimatedHeight: CGFloat = 96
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

            spotlightScrim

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
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(
                        Theme.markCoral,
                        style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                    )
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
            }

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                hintBar
                Spacer(minLength: 0)
            }
            .padding(.top, 32)
            .frame(width: canvasSize.width, alignment: .top)

            ZStack(alignment: .topLeading) {
                if let draftRect = state.draftRect {
                    noteEditorCard(for: draftRect)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.18), value: state.draftRect != nil)
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .ignoresSafeArea()
    }

    private var spotlightScrim: some View {
        let committedRects = state.committed.map(\.rectInPoints).filter { !$0.isEmpty }
        let activeRect = (liveDragRect ?? state.draftRect).flatMap { $0.isEmpty ? nil : $0 }

        return Canvas { context, size in
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .color(.black.opacity(0.22))
            )
            context.blendMode = .destinationOut
            for rect in committedRects {
                context.fill(
                    RoundedRectangle(cornerRadius: 4, style: .continuous).path(in: rect),
                    with: .color(.black)
                )
            }
            if let activeRect {
                context.fill(
                    RoundedRectangle(cornerRadius: 4, style: .continuous).path(in: activeRect),
                    with: .color(.black)
                )
            }
        }
        .compositingGroup()
        .frame(width: canvasSize.width, height: canvasSize.height)
        .allowsHitTesting(false)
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
        let badgeX = min(
            max(rect.minX, Self.screenMargin),
            max(Self.screenMargin, canvasSize.width - 44)
        )
        let badgeY = rect.minY >= 26
            ? rect.minY - 23
            : min(rect.maxY + 4, canvasSize.height - 24)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
                .frame(width: rect.width + 2.5, height: rect.height + 2.5)
                .offset(x: rect.minX - 1.25, y: rect.minY - 1.25)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Theme.markCoral, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)

            Text("#\(mark.number)")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.markCoral, in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                .offset(x: badgeX, y: badgeY)
        }
    }

    private var hintBar: some View {
        HStack(spacing: 10) {
            Text("Drag to mark")

            hudSeparator

            HStack(spacing: 5) {
                keycap("↩")
                Text("Save mark")
            }

            hudSeparator

            HStack(spacing: 5) {
                keycap("⎋")
                Text("Finish")
            }

            if !state.committed.isEmpty {
                Button(action: onFinish) {
                    Text("Done (\(state.committed.count))")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            isHoveringDone && !isInteractionLocked ? Theme.accentHover : Theme.accent,
                            in: Capsule()
                        )
                        .opacity(isInteractionLocked ? 0.42 : 1)
                }
                .buttonStyle(.plain)
                .disabled(isInteractionLocked)
                .onHover { isHoveringDone = $0 }
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Color(white: 0.92))
        .padding(.leading, 14)
        .padding(.trailing, state.committed.isEmpty ? 14 : 4)
        .frame(height: 32)
        .background(Theme.overlayHUD.opacity(0.92), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
        .environment(\.colorScheme, .dark)
        .pointerStyle(.default)
    }

    private var hudSeparator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 12)
    }

    private func keycap(_ symbol: String) -> some View {
        Text(verbatim: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color(white: 0.92))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            )
    }

    private func noteEditorCard(for draftRect: CGRect) -> some View {
        let maxX = max(Self.screenMargin, canvasSize.width - Self.cardWidth - Self.screenMargin)
        let cardX = min(max(draftRect.minX, Self.screenMargin), maxX)

        let belowY = draftRect.maxY + Self.cardGap
        let fitsBelow = belowY + Self.cardEstimatedHeight <= canvasSize.height - Self.screenMargin
        let aboveY = max(Self.screenMargin, draftRect.minY - Self.cardGap - Self.cardEstimatedHeight)
        let maxY = max(Self.screenMargin, canvasSize.height - Self.cardEstimatedHeight - Self.screenMargin)
        let cardY = min(fitsBelow ? belowY : aboveY, maxY)

        let trimmedNote = state.note.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("#\(state.nextNumber)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.markCoral, in: Capsule())

                TextField(
                    "Note",
                    text: $state.note,
                    prompt: Text("What should change here?")
                        .foregroundStyle(Color(white: 0.58))
                )
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(Color(white: 0.96))
                .tint(Theme.accent)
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
            }

            HStack(spacing: 8) {
                if let error = state.error {
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.danger)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                if state.isSaving {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                }

                OverlayCapsuleButton(
                    title: "Cancel",
                    style: .secondary,
                    isDisabled: state.isSaving,
                    action: onCancelDraft
                )

                OverlayCapsuleButton(
                    title: "Save",
                    style: .prominent,
                    isDisabled: state.isSaving || trimmedNote.isEmpty,
                    action: onSave
                )
            }
        }
        .padding(12)
        .frame(width: Self.cardWidth)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.overlayHUD.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.34), radius: 16, y: 6)
        .environment(\.colorScheme, .dark)
        .pointerStyle(.default)
        .offset(x: cardX, y: cardY)
    }
}

private struct OverlayCapsuleButton: View {
    enum Style {
        case secondary
        case prominent
    }

    let title: LocalizedStringKey
    let style: Style
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var fillColor: Color {
        switch style {
        case .secondary:
            isHovering && !isDisabled
                ? Color.white.opacity(0.15)
                : Color.white.opacity(0.09)
        case .prominent:
            isHovering && !isDisabled
                ? Theme.accentHover
                : Theme.accent
        }
    }

    private var textColor: Color {
        switch style {
        case .secondary:
            Color(white: 0.88)
        case .prominent:
            Theme.onAccent
        }
    }

    private var fontWeight: Font.Weight {
        switch style {
        case .secondary:
            .medium
        case .prominent:
            .semibold
        }
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: fontWeight))
                .foregroundStyle(textColor)
                .padding(.horizontal, style == .prominent ? 14 : 12)
                .frame(height: 26)
                .background(fillColor, in: Capsule())
                .opacity(isDisabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovering = $0 }
    }
}
