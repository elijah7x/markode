import SwiftUI

struct OverlayView: View {
    @Bindable var state: OverlayState
    let onSave: () -> Void
    let onCancelDraft: () -> Void
    let onDeleteCommitted: (UUID) -> Void
    let onSelectTool: (OverlayTool) -> Void
    let onAppendAnnotation: (DraftAnnotation) -> Void
    let onApplyCover: (CGRect) -> Void
    let onUndoAnnotation: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var hoveredCommittedID: UUID?
    @State private var noteEditorHeight: CGFloat = Self.noteMinHeight
    @State private var measuredCardHeight: CGFloat = Self.cardEstimatedHeight

    fileprivate nonisolated static let canvasCoordinateSpace = "overlayCanvas"
    fileprivate static let screenMargin: CGFloat = 12
    private static let cardWidth: CGFloat = 420
    private static let cardEstimatedHeight: CGFloat = 152
    private static let noteMinHeight: CGFloat = 42
    private static let noteMaxHeight: CGFloat = 190
    private static let cardGap: CGFloat = 12

    private var canvasSize: CGSize {
        state.frame.screenFrame.size
    }

    private var hoveredCommittedMark: CommittedMark? {
        guard let hoveredCommittedID, state.draftRect == nil, !state.isAdjustingDraft else {
            return nil
        }
        return state.committed.first { $0.id == hoveredCommittedID }
    }

    private var visibleNoteCardRect: CGRect? {
        guard let draftRect = state.draftRect,
              !state.isAdjustingDraft,
              !state.isDrawingAnnotation else {
            return nil
        }
        return noteCardRect(for: draftRect)
    }

    private var hudBannerOpacity: Double {
        reduceTransparency ? 1.0 : 0.92
    }

    private var noteCardFillOpacity: Double {
        reduceTransparency ? 1.0 : 0.95
    }

    private var noteCardAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.16)
    }

    private var noteCardTransition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            OverlayCanvasLayer(
                state: state,
                hoveredCommittedMark: hoveredCommittedMark,
                onAppendAnnotation: onAppendAnnotation,
                onApplyCover: onApplyCover,
                onNewDraftCreated: {
                    noteEditorHeight = Self.noteMinHeight
                }
            )

            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    hintBar
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .named(Self.canvasCoordinateSpace))
                        } action: { newFrame in
                            state.topHUDFrame = newFrame
                        }
                    Spacer(minLength: 0)
                }

                if state.draftRect == nil, let error = state.error, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.statusWarning)
                        .lineLimit(2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.overlayHUD.opacity(hudBannerOpacity), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Theme.statusWarning.opacity(0.35), lineWidth: 0.5)
                        )
                        .environment(\.colorScheme, .dark)
                }
            }
            .padding(.top, 32)
            .frame(width: canvasSize.width, alignment: .top)

            ZStack(alignment: .topLeading) {
                if let draftRect = state.draftRect {
                    let cardRect = visibleNoteCardRect ?? noteCardRect(for: draftRect)
                    let isCardVisible = (visibleNoteCardRect != nil)
                    noteEditorCard(at: cardRect.origin, width: cardRect.width)
                        .opacity(isCardVisible ? 1 : 0)
                        .allowsHitTesting(isCardVisible)
                        .transition(noteCardTransition)
                }
            }
            .animation(noteCardAnimation, value: state.draftRect != nil)
            .animation(noteCardAnimation, value: visibleNoteCardRect != nil)
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .coordinateSpace(name: Self.canvasCoordinateSpace)
        .ignoresSafeArea()
        .onChange(of: visibleNoteCardRect, initial: true) { _, newRect in
            state.noteCardFrame = newRect ?? .zero
        }
        .onChange(of: state.draftRect == nil) { _, isNil in
            if isNil {
                noteEditorHeight = Self.noteMinHeight
                measuredCardHeight = Self.cardEstimatedHeight
            }
        }
    }

    // MARK: - Top HUD

    private var activeToolHint: LocalizedStringKey {
        switch state.activeTool {
        case .select:
            "Drag edges to resize"
        case .arrow:
            "Drag to draw arrow"
        case .rect:
            "Drag to draw rectangle"
        case .highlight:
            "Drag to highlight"
        case .cover:
            "Drag to cover an area"
        }
    }

    private var hintBar: some View {
        HStack(spacing: 10) {
            if state.activeTool != .select {
                Text(activeToolHint)

                hudSeparator

                HStack(spacing: 5) {
                    keycap("⎋")
                    Text("Cancel")
                }
            } else if state.draftRect != nil {
                Text("Drag edges to resize")

                hudSeparator

                HStack(spacing: 5) {
                    keycap("↩")
                    Text("Save")
                }

                hudSeparator

                HStack(spacing: 5) {
                    keycap("⎋")
                    Text("Cancel")
                }
            } else if state.committed.isEmpty {
                Text("Drag to mark")

                hudSeparator

                Text("Right-click or Esc to cancel")
            } else {
                savedChipsStrip

                hudSeparator

                Text("Drag to mark")

                hudSeparator

                HStack(spacing: 5) {
                    keycap("↩")
                    Text("Exit")
                }
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Color(white: 0.92))
        .padding(
            .leading,
            state.activeTool == .select && state.draftRect == nil && !state.committed.isEmpty ? 6 : 14
        )
        .padding(.trailing, 14)
        .frame(height: 32)
        .background(Theme.overlayHUD.opacity(hudBannerOpacity), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
        .environment(\.colorScheme, .dark)
        .pointerStyle(.default)
    }

    private var savedChipsStrip: some View {
        let maxStripWidth = max(120, min(canvasSize.width * 0.42, 320))
        let chips = HStack(spacing: 5) {
            ForEach(state.committed) { mark in
                savedChip(for: mark)
            }
        }
        // A flexible frame would stretch the capsule even for a single chip.
        let chipsWidth = state.committed.reduce(CGFloat(0)) { width, mark in
            width + 26 + 8 * CGFloat(String(mark.number).count)
        }
        return Group {
            if chipsWidth <= maxStripWidth {
                chips.fixedSize()
            } else {
                ScrollView(.horizontal, showsIndicators: false) { chips }
                    .frame(width: maxStripWidth)
            }
        }
    }

    private func savedChip(for mark: CommittedMark) -> some View {
        let isHovered = hoveredCommittedID == mark.id
        return Text("#\(mark.number)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(isHovered ? Theme.onAccent : Color(white: 0.94))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                isHovered ? Theme.accent : Color.white.opacity(0.14),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered ? Theme.accent : Color.white.opacity(0.18),
                        lineWidth: 0.5
                    )
            )
            .contentShape(Capsule())
            .help(chipTooltip(for: mark))
            .onHover { hovering in
                if hovering {
                    hoveredCommittedID = mark.id
                } else if hoveredCommittedID == mark.id {
                    hoveredCommittedID = nil
                }
            }
            .contextMenu {
                Button("Delete", role: .destructive) {
                    if hoveredCommittedID == mark.id {
                        hoveredCommittedID = nil
                    }
                    onDeleteCommitted(mark.id)
                }
            }
    }

    private func chipTooltip(for mark: CommittedMark) -> String {
        let hint = String(localized: "Right-click to delete")
        if mark.note.isEmpty {
            return hint
        }
        return "\(mark.note) — \(hint)"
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

    // MARK: - Note Editor Card

    private func noteCardRect(for draftRect: CGRect) -> CGRect {
        let effectiveWidth = min(
            Self.cardWidth,
            max(280, canvasSize.width - Self.screenMargin * 2)
        )
        let cardHeight = measuredCardHeight
        let maxX = max(Self.screenMargin, canvasSize.width - effectiveWidth - Self.screenMargin)
        let cardX = min(max(draftRect.minX, Self.screenMargin), maxX)

        let belowY = draftRect.maxY + Self.cardGap
        let fitsBelow = belowY + cardHeight <= canvasSize.height - Self.screenMargin
        let aboveY = max(Self.screenMargin, draftRect.minY - Self.cardGap - cardHeight)
        let maxY = max(Self.screenMargin, canvasSize.height - cardHeight - Self.screenMargin)
        let cardY = min(fitsBelow ? belowY : aboveY, maxY)

        return CGRect(x: cardX, y: cardY, width: effectiveWidth, height: cardHeight)
    }

    private var annotationToolbarRow: some View {
        HStack(spacing: 4) {
            OverlayToolButton(
                systemName: "arrow.up.right",
                isActive: state.activeTool == .arrow,
                isAvailable: true,
                isDisabled: state.isSaving,
                help: String(localized: "Arrow (⌘1)"),
                action: { onSelectTool(.arrow) }
            )

            OverlayToolButton(
                systemName: "rectangle.dashed",
                isActive: state.activeTool == .rect,
                isAvailable: true,
                isDisabled: state.isSaving,
                help: String(localized: "Rectangle (⌘2)"),
                action: { onSelectTool(.rect) }
            )

            OverlayToolButton(
                systemName: "highlighter",
                isActive: state.activeTool == .highlight,
                isAvailable: true,
                isDisabled: state.isSaving,
                help: String(localized: "Highlighter (⌘3)"),
                action: { onSelectTool(.highlight) }
            )

            OverlayToolButton(
                systemName: "rectangle.fill",
                isActive: state.activeTool == .cover,
                isAvailable: state.canUseCover,
                isDisabled: state.isSaving,
                help: state.canUseCover
                    ? String(localized: "Cover (⌘4)")
                    : String(localized: "Cover is only available before saving the first mark"),
                action: { onSelectTool(.cover) }
            )

            Spacer(minLength: 8)

            if !state.draftUndoStack.isEmpty {
                HStack(spacing: 5) {
                    Text("\(state.draftUndoStack.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color(white: 0.54))

                    OverlayToolButton(
                        systemName: "arrow.uturn.backward",
                        isActive: false,
                        isAvailable: true,
                        isDisabled: state.isSaving,
                        help: String(localized: "Undo annotation (⌘Z)"),
                        action: onUndoAnnotation
                    )
                }
            }
        }
        .frame(height: 26)
    }

    private func noteEditorCard(at origin: CGPoint, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            annotationToolbarRow

            OverlayNoteTextView(
                text: $state.note,
                placeholder: String(localized: "Optional note (Return to save)"),
                isDisabled: state.isSaving,
                focusRequestToken: state.focusNoteRequestToken,
                blurRequestToken: state.blurNoteRequestToken,
                minHeight: Self.noteMinHeight,
                maxHeight: Self.noteMaxHeight,
                onFocusChange: { focused in
                    state.isNoteFocused = focused
                    if focused, state.activeTool != .select {
                        state.activeTool = .select
                    }
                },
                onHeightChange: { newHeight in
                    let clamped = min(max(newHeight, Self.noteMinHeight), Self.noteMaxHeight)
                    if abs(noteEditorHeight - clamped) > 0.5 {
                        noteEditorHeight = clamped
                    }
                },
                onSubmit: onSave,
                onCancel: {
                    if state.activeTool != .select {
                        state.activeTool = .select
                    } else {
                        onCancelDraft()
                    }
                }
            )
            .frame(height: noteEditorHeight)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.065))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        state.isNoteFocused ? Theme.accent.opacity(0.55) : Color.white.opacity(0.11),
                        lineWidth: 1
                    )
            )

            HStack(spacing: 8) {
                Text("#\(state.nextNumber)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.accent, in: Capsule())

                if let error = state.error {
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.statusWarning)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("⇧↩ New line")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.52))
                        .lineLimit(1)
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
                    isDisabled: state.isSaving,
                    action: onSave
                )
            }
        }
        .padding(12)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.overlayHUD.opacity(noteCardFillOpacity))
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
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            if newHeight > 0 {
                measuredCardHeight = newHeight
            }
        }
        .environment(\.colorScheme, .dark)
        .pointerStyle(.default)
        .offset(x: origin.x, y: origin.y)
    }
}

// MARK: - Interactive Canvas Layer

private struct OverlayCanvasLayer: View {
    @Bindable var state: OverlayState
    let hoveredCommittedMark: CommittedMark?
    let onAppendAnnotation: (DraftAnnotation) -> Void
    let onApplyCover: (CGRect) -> Void
    let onNewDraftCreated: () -> Void

    private nonisolated enum LiveAnnotationStroke: Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case rect(CGRect)
        case highlight(points: [CGPoint])
        case cover(CGRect)
    }

    private nonisolated enum DraftAdjustment: Equatable, Sendable {
        case move(CGRect)
        case resize(CGRect)

        var rect: CGRect {
            switch self {
            case .move(let rect), .resize(let rect):
                rect
            }
        }

        var isMoving: Bool {
            if case .move = self { return true }
            return false
        }
    }

    @State private var liveDragRect: CGRect?
    @State private var liveStroke: LiveAnnotationStroke?
    @State private var activeDragTool: OverlayTool?
    @State private var isActiveDrag = false
    @State private var isActiveDragCancelled = false
    @GestureState private var draftAdjustment: DraftAdjustment?
    @State private var isAdjustmentCancelled = false

    private static let minSelectionSize: CGFloat = 12
    private static let minAnnotationSize: CGFloat = 6
    private static let minHighlightStep: CGFloat = 2.5
    private static let handleVisualSize: CGFloat = 7
    private static let handleHitSize: CGFloat = 14

    private nonisolated static let coverFillColor = Color(
        .sRGB,
        red: 0.16,
        green: 0.17,
        blue: 0.19,
        opacity: 1.0
    )
    private nonisolated static let highlightStrokeColor = Color(
        .sRGB,
        red: 1.0,
        green: 214.0 / 255.0,
        blue: 10.0 / 255.0,
        opacity: 0.38
    )
    private nonisolated static let secondaryRectStrokeColor = Color(
        .sRGB,
        red: 242.0 / 255.0,
        green: 153.0 / 255.0,
        blue: 50.0 / 255.0,
        opacity: 1.0
    )
    private nonisolated static let arrowColor = Color(
        .sRGB,
        red: 235.0 / 255.0,
        green: 77.0 / 255.0,
        blue: 61.0 / 255.0,
        opacity: 1.0
    )

    /// Order places edges before corners so corners always win hit-testing in overlap zones.
    private enum ResizeHandle: CaseIterable, Identifiable {
        case top
        case bottom
        case leading
        case trailing
        case topLeading
        case topTrailing
        case bottomLeading
        case bottomTrailing

        var id: Self { self }

        var pointerStyle: PointerStyle {
            switch self {
            case .top:
                .frameResize(position: .top, directions: .all)
            case .bottom:
                .frameResize(position: .bottom, directions: .all)
            case .leading:
                .frameResize(position: .leading, directions: .all)
            case .trailing:
                .frameResize(position: .trailing, directions: .all)
            case .topLeading:
                .frameResize(position: .topLeading, directions: .all)
            case .topTrailing:
                .frameResize(position: .topTrailing, directions: .all)
            case .bottomLeading:
                .frameResize(position: .bottomLeading, directions: .all)
            case .bottomTrailing:
                .frameResize(position: .bottomTrailing, directions: .all)
            }
        }
    }

    private var canvasSize: CGSize {
        state.frame.screenFrame.size
    }

    private var effectiveDraftAdjustment: DraftAdjustment? {
        isAdjustmentCancelled ? nil : draftAdjustment
    }

    private var displayedDraftRect: CGRect? {
        effectiveDraftAdjustment?.rect ?? state.draftRect
    }

    private var activeRect: CGRect? {
        (liveDragRect ?? displayedDraftRect).flatMap { $0.isEmpty ? nil : $0 }
    }

    private var isMovingDraft: Bool {
        effectiveDraftAdjustment?.isMoving == true
    }

    private var isActivelyAdjusting: Bool {
        liveDragRect != nil || effectiveDraftAdjustment != nil
    }

    private var hasVisibleAnnotations: Bool {
        if liveStroke != nil {
            return true
        }
        if state.draftRect != nil, !state.draftAnnotations.isEmpty {
            return true
        }
        if let hoveredCommittedMark, !hoveredCommittedMark.annotationsInPoints.isEmpty {
            return true
        }
        return false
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

            if !state.redactionRects.isEmpty {
                redactionRectsCanvas
                    .allowsHitTesting(false)
            }

            spotlightScrim

            Color.clear
                .frame(width: canvasSize.width, height: canvasSize.height)
                .contentShape(Rectangle())
                .pointerStyle(state.isSaving ? .default : .rectSelection)
                .gesture(canvasDrawGesture)

            if hasVisibleAnnotations {
                annotationsCanvas
                    .allowsHitTesting(false)
            }

            if let hoveredMark = hoveredCommittedMark {
                hoveredMarkPreview(hoveredMark)
                    .allowsHitTesting(false)
            }

            if let rect = liveDragRect {
                selectionStrokeView(for: rect)
                    .allowsHitTesting(false)
            } else if let draftRect = displayedDraftRect {
                draftSelectionOverlay(for: draftRect)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .onChange(of: isActivelyAdjusting) { _, adjusting in
            if state.isAdjustingDraft != adjusting {
                state.isAdjustingDraft = adjusting
            }
        }
        .onChange(of: draftAdjustment == nil) { _, isNil in
            if isNil {
                isAdjustmentCancelled = false
            }
        }
        .onChange(of: state.cancelActiveStrokeToken) { _, _ in
            if isActiveDrag {
                isActiveDragCancelled = true
            }
            if draftAdjustment != nil {
                isAdjustmentCancelled = true
            }
            liveDragRect = nil
            liveStroke = nil
            state.isDrawingAnnotation = false
            state.isAdjustingDraft = false
        }
        .onChange(of: state.draftRect == nil) { _, isNil in
            if isNil {
                if isActiveDrag {
                    isActiveDragCancelled = true
                }
                if draftAdjustment != nil {
                    isAdjustmentCancelled = true
                }
                liveDragRect = nil
                liveStroke = nil
                state.isAdjustingDraft = false
            }
        }
    }

    private var redactionRectsCanvas: some View {
        let rects = state.redactionRects
        return Canvas { context, _ in
            for rect in rects {
                context.fill(Path(rect), with: .color(Self.coverFillColor))
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var spotlightScrim: some View {
        let cutoutRect = activeRect ?? hoveredCommittedMark?.rectInPoints

        return Canvas { context, size in
            var path = Path(CGRect(origin: .zero, size: size))
            if let cutoutRect, !cutoutRect.isEmpty {
                path.addPath(
                    RoundedRectangle(cornerRadius: 4, style: .continuous).path(in: cutoutRect)
                )
            }
            context.fill(
                path,
                with: .color(.black.opacity(0.22)),
                style: FillStyle(eoFill: true)
            )
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .allowsHitTesting(false)
    }

    // MARK: - Live Vector Annotation Rendering

    private var annotationsCanvas: some View {
        let hoverAnnotations = hoveredCommittedMark?.annotationsInPoints ?? []
        let committedDraftAnnotations = state.draftRect != nil ? state.draftAnnotations : []
        let currentLiveStroke = liveStroke

        return Canvas { context, _ in
            for annotation in hoverAnnotations {
                Self.drawAnnotation(annotation, in: &context)
            }
            for annotation in committedDraftAnnotations {
                Self.drawAnnotation(annotation, in: &context)
            }
            if let currentLiveStroke {
                switch currentLiveStroke {
                case .arrow(let from, let to):
                    Self.drawArrow(from: from, to: to, in: &context)
                case .rect(let rect):
                    Self.drawSecondaryRect(rect, in: &context)
                case .highlight(let points):
                    Self.drawHighlight(points: points, in: &context)
                case .cover(let rect):
                    Self.drawLiveCoverPreview(rect, in: &context)
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private nonisolated static func drawAnnotation(
        _ annotation: DraftAnnotation,
        in context: inout GraphicsContext
    ) {
        switch annotation {
        case .arrow(let from, let to):
            drawArrow(from: from, to: to, in: &context)
        case .rect(let rect):
            drawSecondaryRect(rect, in: &context)
        case .highlight(let points):
            drawHighlight(points: points, in: &context)
        }
    }

    private nonisolated static func drawHighlight(
        points: [CGPoint],
        in context: inout GraphicsContext
    ) {
        guard points.count >= 2 else { return }
        var path = Path()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        context.stroke(
            path,
            with: .color(highlightStrokeColor),
            style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round)
        )
    }

    private nonisolated static func drawSecondaryRect(
        _ rect: CGRect,
        in context: inout GraphicsContext
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let path = RoundedRectangle(cornerRadius: 2, style: .continuous).path(in: rect)
        context.stroke(
            path,
            with: .color(secondaryRectStrokeColor),
            style: StrokeStyle(lineWidth: 2, lineCap: .butt, lineJoin: .round, dash: [5, 3])
        )
    }

    private nonisolated static func drawArrow(
        from: CGPoint,
        to: CGPoint,
        in context: inout GraphicsContext
    ) {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return }

        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux

        let headLength = min(13.0, max(7.0, length * 0.45))
        let headHalfWidth = headLength * 0.46
        let baseX = to.x - ux * headLength
        let baseY = to.y - uy * headLength

        if length > headLength * 0.75 {
            var shaft = Path()
            shaft.move(to: from)
            shaft.addLine(
                to: CGPoint(
                    x: to.x - ux * (headLength * 0.7),
                    y: to.y - uy * (headLength * 0.7)
                )
            )
            context.stroke(
                shaft,
                with: .color(arrowColor),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
            )
        }

        var head = Path()
        head.move(to: to)
        head.addLine(
            to: CGPoint(
                x: baseX + px * headHalfWidth,
                y: baseY + py * headHalfWidth
            )
        )
        head.addLine(
            to: CGPoint(
                x: baseX - px * headHalfWidth,
                y: baseY - py * headHalfWidth
            )
        )
        head.closeSubpath()
        context.fill(head, with: .color(arrowColor))
    }

    private nonisolated static func drawLiveCoverPreview(
        _ rect: CGRect,
        in context: inout GraphicsContext
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let path = Path(rect)
        context.fill(path, with: .color(coverFillColor))
        context.stroke(
            path,
            with: .color(Color.white.opacity(0.65)),
            style: StrokeStyle(lineWidth: 1, dash: [5, 3])
        )
    }

    // MARK: - Selection & Annotation Drawing, Moving & Resizing

    private var canvasDrawGesture: some Gesture {
        DragGesture(minimumDistance: 2.5, coordinateSpace: .named(OverlayView.canvasCoordinateSpace))
            .onChanged { value in
                if !isActiveDrag {
                    isActiveDrag = true
                    isActiveDragCancelled = false
                    activeDragTool = state.activeTool
                }
                guard !isActiveDragCancelled, !state.isSaving else { return }

                let tool = activeDragTool ?? state.activeTool
                switch tool {
                case .select:
                    liveDragRect = normalizedRect(from: value.startLocation, to: value.location)
                case .arrow:
                    if !state.isDrawingAnnotation {
                        state.isDrawingAnnotation = true
                    }
                    liveStroke = .arrow(
                        from: clampedPoint(value.startLocation),
                        to: clampedPoint(value.location)
                    )
                case .rect:
                    if !state.isDrawingAnnotation {
                        state.isDrawingAnnotation = true
                    }
                    liveStroke = .rect(
                        normalizedRect(from: value.startLocation, to: value.location)
                    )
                case .highlight:
                    if !state.isDrawingAnnotation {
                        state.isDrawingAnnotation = true
                    }
                    let start = clampedPoint(value.startLocation)
                    let current = clampedPoint(value.location)
                    if case .highlight(var points) = liveStroke {
                        if let last = points.last,
                           hypot(current.x - last.x, current.y - last.y) >= Self.minHighlightStep {
                            points.append(current)
                            liveStroke = .highlight(points: points)
                        }
                    } else {
                        var points = [start]
                        if hypot(current.x - start.x, current.y - start.y) >= Self.minHighlightStep {
                            points.append(current)
                        }
                        liveStroke = .highlight(points: points)
                    }
                case .cover:
                    guard state.canUseCover else { return }
                    if !state.isDrawingAnnotation {
                        state.isDrawingAnnotation = true
                    }
                    liveStroke = .cover(
                        normalizedRect(from: value.startLocation, to: value.location)
                    )
                }
            }
            .onEnded { value in
                let tool = activeDragTool ?? state.activeTool
                let wasCancelled = isActiveDragCancelled
                defer {
                    isActiveDrag = false
                    isActiveDragCancelled = false
                    activeDragTool = nil
                }

                switch tool {
                case .select:
                    guard !wasCancelled, !state.isSaving else {
                        liveDragRect = nil
                        state.isAdjustingDraft = false
                        return
                    }
                    let rect = normalizedRect(from: value.startLocation, to: value.location)
                    liveDragRect = nil
                    state.isAdjustingDraft = false
                    if rect.width >= Self.minSelectionSize, rect.height >= Self.minSelectionSize {
                        let isNewDraft = (state.draftRect == nil)
                        if isNewDraft {
                            state.note = ""
                            onNewDraftCreated()
                        }
                        state.error = nil
                        state.draftRect = rect
                        if isNewDraft {
                            state.focusNoteRequestToken += 1
                        }
                    }
                case .arrow, .rect, .highlight, .cover:
                    let finishedStroke = liveStroke
                    liveStroke = nil

                    if wasCancelled {
                        state.isDrawingAnnotation = false
                        return
                    }

                    defer {
                        state.isDrawingAnnotation = false
                        state.activeTool = .select
                    }

                    guard !state.isSaving, state.draftRect != nil else { return }

                    switch tool {
                    case .select:
                        break
                    case .arrow:
                        let from = clampedPoint(value.startLocation)
                        let to = clampedPoint(value.location)
                        if hypot(to.x - from.x, to.y - from.y) >= Self.minAnnotationSize {
                            onAppendAnnotation(.arrow(from: from, to: to))
                        }
                    case .rect:
                        let rect = normalizedRect(from: value.startLocation, to: value.location)
                        if rect.width >= Self.minAnnotationSize,
                           rect.height >= Self.minAnnotationSize {
                            onAppendAnnotation(.rect(rect))
                        }
                    case .highlight:
                        var points: [CGPoint]
                        if case .highlight(let recorded) = finishedStroke {
                            points = recorded
                        } else {
                            points = [clampedPoint(value.startLocation)]
                        }
                        let endPoint = clampedPoint(value.location)
                        if let last = points.last,
                           hypot(endPoint.x - last.x, endPoint.y - last.y) >= Self.minHighlightStep {
                            points.append(endPoint)
                        }
                        if points.count >= 2 {
                            onAppendAnnotation(.highlight(points: points))
                        }
                    case .cover:
                        guard state.canUseCover else { return }
                        let rect = normalizedRect(from: value.startLocation, to: value.location)
                        if rect.width >= Self.minAnnotationSize,
                           rect.height >= Self.minAnnotationSize {
                            onApplyCover(rect)
                        }
                    }
                }
            }
    }

    private var moveDraftGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(OverlayView.canvasCoordinateSpace))
            .updating($draftAdjustment) { value, adjustment, _ in
                guard !state.isSaving,
                      state.activeTool == .select,
                      let startRect = state.draftRect else {
                    adjustment = nil
                    return
                }
                adjustment = .move(
                    movedRect(from: startRect, translation: value.translation)
                )
            }
            .onEnded { value in
                let wasCancelled = isAdjustmentCancelled
                isAdjustmentCancelled = false
                guard !wasCancelled,
                      !state.isSaving,
                      state.activeTool == .select,
                      let startRect = state.draftRect else {
                    return
                }
                state.draftRect = movedRect(from: startRect, translation: value.translation)
            }
    }

    private func resizeGesture(for handle: ResizeHandle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(OverlayView.canvasCoordinateSpace))
            .updating($draftAdjustment) { value, adjustment, _ in
                guard !state.isSaving,
                      state.activeTool == .select,
                      let startRect = state.draftRect else {
                    adjustment = nil
                    return
                }
                adjustment = .resize(
                    resizedRect(
                        from: startRect,
                        handle: handle,
                        translation: value.translation
                    )
                )
            }
            .onEnded { value in
                let wasCancelled = isAdjustmentCancelled
                isAdjustmentCancelled = false
                guard !wasCancelled,
                      !state.isSaving,
                      state.activeTool == .select,
                      let startRect = state.draftRect else {
                    return
                }
                state.draftRect = resizedRect(
                    from: startRect,
                    handle: handle,
                    translation: value.translation
                )
            }
    }

    @ViewBuilder
    private func draftSelectionOverlay(for rect: CGRect) -> some View {
        let canAdjustSelection = !state.isSaving && state.activeTool == .select

        ZStack(alignment: .topLeading) {
            selectionStrokeView(for: rect)
                .allowsHitTesting(false)

            Color.clear
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .offset(x: rect.minX, y: rect.minY)
                .pointerStyle(isMovingDraft ? .grabActive : .grabIdle)
                .gesture(moveDraftGesture)
                .allowsHitTesting(canAdjustSelection)

            ForEach(ResizeHandle.allCases) { handle in
                let hitRect = handleHitRect(for: handle, in: rect)
                ZStack {
                    Color.clear
                    Circle()
                        .fill(Color.white)
                        .overlay(
                            Circle()
                                .stroke(Theme.accent, lineWidth: 1.5)
                        )
                        .frame(width: Self.handleVisualSize, height: Self.handleVisualSize)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                }
                .frame(width: hitRect.width, height: hitRect.height)
                .contentShape(Rectangle())
                .offset(x: hitRect.minX, y: hitRect.minY)
                .pointerStyle(handle.pointerStyle)
                .gesture(resizeGesture(for: handle))
                .opacity(state.activeTool == .select ? 1 : 0)
                .allowsHitTesting(canAdjustSelection)
            }
        }
    }

    @ViewBuilder
    private func selectionStrokeView(for rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(Color.white.opacity(0.6), lineWidth: 0.5)
                .frame(width: rect.width + 2.5, height: rect.height + 2.5)
                .offset(x: rect.minX - 1.25, y: rect.minY - 1.25)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Theme.accent, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    @ViewBuilder
    private func hoveredMarkPreview(_ mark: CommittedMark) -> some View {
        let rect = mark.rectInPoints
        let badgeX = min(
            max(rect.minX, OverlayView.screenMargin),
            max(OverlayView.screenMargin, canvasSize.width - 44)
        )
        let badgeY = rect.minY >= 26
            ? rect.minY - 23
            : min(rect.maxY + 4, canvasSize.height - 24)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(Color.white.opacity(0.45), lineWidth: 0.5)
                .frame(width: rect.width + 2.5, height: rect.height + 2.5)
                .offset(x: rect.minX - 1.25, y: rect.minY - 1.25)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Theme.accent.opacity(0.85), lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)

            Text("#\(mark.number)")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.accent, in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                .offset(x: badgeX, y: badgeY)
        }
    }

    private func handleHitRect(for handle: ResizeHandle, in rect: CGRect) -> CGRect {
        let hit = Self.handleHitSize
        let half = hit / 2
        switch handle {
        case .top:
            return CGRect(x: rect.minX, y: rect.minY - half, width: rect.width, height: hit)
        case .bottom:
            return CGRect(x: rect.minX, y: rect.maxY - half, width: rect.width, height: hit)
        case .leading:
            return CGRect(x: rect.minX - half, y: rect.minY, width: hit, height: rect.height)
        case .trailing:
            return CGRect(x: rect.maxX - half, y: rect.minY, width: hit, height: rect.height)
        case .topLeading:
            return CGRect(x: rect.minX - half, y: rect.minY - half, width: hit, height: hit)
        case .topTrailing:
            return CGRect(x: rect.maxX - half, y: rect.minY - half, width: hit, height: hit)
        case .bottomLeading:
            return CGRect(x: rect.minX - half, y: rect.maxY - half, width: hit, height: hit)
        case .bottomTrailing:
            return CGRect(x: rect.maxX - half, y: rect.maxY - half, width: hit, height: hit)
        }
    }

    private func clampedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), canvasSize.width),
            y: min(max(0, point.y), canvasSize.height)
        )
    }

    private func normalizedRect(from start: CGPoint, to current: CGPoint) -> CGRect {
        let clampedStart = clampedPoint(start)
        let clampedCurrent = clampedPoint(current)
        return CGRect(
            x: min(clampedStart.x, clampedCurrent.x),
            y: min(clampedStart.y, clampedCurrent.y),
            width: abs(clampedCurrent.x - clampedStart.x),
            height: abs(clampedCurrent.y - clampedStart.y)
        )
    }

    private func movedRect(from startRect: CGRect, translation: CGSize) -> CGRect {
        let maxOriginX = max(0, canvasSize.width - startRect.width)
        let maxOriginY = max(0, canvasSize.height - startRect.height)
        let newX = min(max(0, startRect.minX + translation.width), maxOriginX)
        let newY = min(max(0, startRect.minY + translation.height), maxOriginY)
        return CGRect(x: newX, y: newY, width: startRect.width, height: startRect.height)
    }

    private func resizedRect(
        from startRect: CGRect,
        handle: ResizeHandle,
        translation: CGSize
    ) -> CGRect {
        var minX = startRect.minX
        var maxX = startRect.maxX
        var minY = startRect.minY
        var maxY = startRect.maxY

        switch handle {
        case .topLeading:
            (minX, maxX) = resizedSpan(
                fixed: startRect.maxX,
                moving: startRect.minX + translation.width,
                limit: canvasSize.width,
                preferNegative: true
            )
            (minY, maxY) = resizedSpan(
                fixed: startRect.maxY,
                moving: startRect.minY + translation.height,
                limit: canvasSize.height,
                preferNegative: true
            )
        case .top:
            (minY, maxY) = resizedSpan(
                fixed: startRect.maxY,
                moving: startRect.minY + translation.height,
                limit: canvasSize.height,
                preferNegative: true
            )
        case .topTrailing:
            (minX, maxX) = resizedSpan(
                fixed: startRect.minX,
                moving: startRect.maxX + translation.width,
                limit: canvasSize.width,
                preferNegative: false
            )
            (minY, maxY) = resizedSpan(
                fixed: startRect.maxY,
                moving: startRect.minY + translation.height,
                limit: canvasSize.height,
                preferNegative: true
            )
        case .leading:
            (minX, maxX) = resizedSpan(
                fixed: startRect.maxX,
                moving: startRect.minX + translation.width,
                limit: canvasSize.width,
                preferNegative: true
            )
        case .trailing:
            (minX, maxX) = resizedSpan(
                fixed: startRect.minX,
                moving: startRect.maxX + translation.width,
                limit: canvasSize.width,
                preferNegative: false
            )
        case .bottomLeading:
            (minX, maxX) = resizedSpan(
                fixed: startRect.maxX,
                moving: startRect.minX + translation.width,
                limit: canvasSize.width,
                preferNegative: true
            )
            (minY, maxY) = resizedSpan(
                fixed: startRect.minY,
                moving: startRect.maxY + translation.height,
                limit: canvasSize.height,
                preferNegative: false
            )
        case .bottom:
            (minY, maxY) = resizedSpan(
                fixed: startRect.minY,
                moving: startRect.maxY + translation.height,
                limit: canvasSize.height,
                preferNegative: false
            )
        case .bottomTrailing:
            (minX, maxX) = resizedSpan(
                fixed: startRect.minX,
                moving: startRect.maxX + translation.width,
                limit: canvasSize.width,
                preferNegative: false
            )
            (minY, maxY) = resizedSpan(
                fixed: startRect.minY,
                moving: startRect.maxY + translation.height,
                limit: canvasSize.height,
                preferNegative: false
            )
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func resizedSpan(
        fixed: CGFloat,
        moving: CGFloat,
        limit: CGFloat,
        preferNegative: Bool
    ) -> (CGFloat, CGFloat) {
        let clampedMoving = min(max(0, moving), limit)
        let delta = clampedMoving - fixed
        if abs(delta) >= Self.minSelectionSize {
            return (min(fixed, clampedMoving), max(fixed, clampedMoving))
        }
        let sign: CGFloat
        if delta < 0 {
            sign = -1
        } else if delta > 0 {
            sign = 1
        } else {
            sign = preferNegative ? -1 : 1
        }
        var target = fixed + sign * Self.minSelectionSize
        if target < 0 {
            target = fixed + Self.minSelectionSize
        } else if target > limit {
            target = fixed - Self.minSelectionSize
        }
        return (max(0, min(fixed, target)), min(limit, max(fixed, target)))
    }
}

private struct OverlayToolButton: View {
    let systemName: String
    let isActive: Bool
    let isAvailable: Bool
    let isDisabled: Bool
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    private var isInteractive: Bool {
        isAvailable && !isDisabled
    }

    private var fillColor: Color {
        if isActive {
            return isHovering && isInteractive ? Theme.accentHover : Theme.accent
        }
        return isHovering && isInteractive
            ? Color.white.opacity(0.14)
            : Color.white.opacity(0.06)
    }

    private var borderColor: Color {
        if isActive {
            return .clear
        }
        return Color.white.opacity(isHovering && isInteractive ? 0.16 : 0.08)
    }

    private var iconColor: Color {
        if isActive {
            return Theme.onAccent
        }
        return isHovering && isInteractive ? Color(white: 0.96) : Color(white: 0.80)
    }

    private var effectiveOpacity: Double {
        if !isAvailable {
            return 0.35
        }
        return isDisabled ? 0.45 : 1.0
    }

    var body: some View {
        Button {
            guard isInteractive else { return }
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 26, height: 24)
                .background(
                    fillColor,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(effectiveOpacity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: help))
        .help(help)
        .onHover { hovering in
            isHovering = hovering
        }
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
