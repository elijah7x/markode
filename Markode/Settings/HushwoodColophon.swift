import AppKit
import AppUpdateKit
import SwiftUI

// MARK: - Colophon Palette Helpers

enum ColophonTheme {
    static func overlay(_ alpha: Double) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                if isDark {
                    return NSColor(
                        srgbRed: 0xE2 / 255.0,
                        green: 0xEC / 255.0,
                        blue: 0xF8 / 255.0,
                        alpha: CGFloat(alpha)
                    )
                }
                return NSColor(
                    srgbRed: 0x13 / 255.0,
                    green: 0x1D / 255.0,
                    blue: 0x2B / 255.0,
                    alpha: CGFloat(alpha)
                )
            }
        )
    }

    static let statusSuccess = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if isDark {
                return NSColor(
                    srgbRed: 0x4C / 255.0,
                    green: 0xC9 / 255.0,
                    blue: 0x7A / 255.0,
                    alpha: 1.0
                )
            }
            return NSColor(
                srgbRed: 0x26 / 255.0,
                green: 0x8A / 255.0,
                blue: 0x4A / 255.0,
                alpha: 1.0
            )
        }
    )

    static let releaseNewFeaturesTint = Color(
        red: 0x17 / 255.0,
        green: 0x70 / 255.0,
        blue: 0xD9 / 255.0
    )
    static let releaseBugFixesTint = Color(
        red: 0xE6 / 255.0,
        green: 0x4D / 255.0,
        blue: 0x3D / 255.0
    )
    static let releaseRefinementsTint = Color(
        red: 0x6E / 255.0,
        green: 0x3A / 255.0,
        blue: 0xB8 / 255.0
    )
}

// MARK: - Native AppKit Anchored Popover

extension View {
    /// Presents `content` in an AppKit `NSPopover` anchored once to a real backing view
    /// for this view's bounds so open popovers never drift in long-running windows.
    func anchoredPopover<PopoverContent: View>(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .bottom,
        @ViewBuilder content: @escaping () -> PopoverContent
    ) -> some View {
        modifier(
            MarkodeAnchoredPopoverModifier(
                isPresented: isPresented,
                arrowEdge: arrowEdge,
                popoverContent: content
            )
        )
    }
}

private struct MarkodeAnchoredPopoverModifier<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let popoverContent: () -> PopoverContent

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var coordinator = MarkodeAnchoredPopoverCoordinator()
    @State private var isAnchorMounted = false

    func body(content: Content) -> some View {
        content
            .background {
                if isAnchorMounted {
                    MarkodePopoverAnchorRepresentable(
                        coordinator: coordinator,
                        makeRoot: makeRootContent
                    )
                    .allowsHitTesting(false)
                    .focusable(false)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: isPresented, initial: true) { _, shown in
                bindCallbacks()
                if shown {
                    if coordinator.isReopenFromClosingClick() {
                        isPresented = false
                        return
                    }
                    isAnchorMounted = true
                    present()
                } else {
                    coordinator.close()
                }
            }
            .onDisappear {
                coordinator.close()
            }
    }

    private func bindCallbacks() {
        coordinator.onDismiss = { isPresented = false }
        coordinator.onDidClose = {
            if !isPresented {
                isAnchorMounted = false
            }
        }
    }

    private func makeRootContent() -> AnyView {
        AnyView(
            popoverContent()
                .environment(\.locale, locale)
        )
    }

    private func present() {
        let animate = !reduceMotion
        coordinator.scheduleShow {
            guard isPresented else {
                coordinator.onDidClose?()
                return
            }
            coordinator.show(
                root: makeRootContent(),
                arrowEdge: arrowEdge,
                animates: animate
            )
        }
    }
}

private final class MarkodePopoverAnchorView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct MarkodePopoverAnchorRepresentable: NSViewRepresentable {
    let coordinator: MarkodeAnchoredPopoverCoordinator
    let makeRoot: @MainActor () -> AnyView

    func makeNSView(context: Context) -> MarkodePopoverAnchorView {
        let view = MarkodePopoverAnchorView(frame: .zero)
        coordinator.anchorView = view
        return view
    }

    func updateNSView(_ nsView: MarkodePopoverAnchorView, context: Context) {
        coordinator.anchorView = nsView
        if coordinator.isShown {
            coordinator.update(makeRoot())
        }
    }
}

@MainActor
private final class MarkodeAnchoredPopoverCoordinator: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    private var host: NSHostingController<AnyView>?
    private var fixedSize: NSSize?
    private var fixedScrolls = false
    private var appearanceObservation: NSKeyValueObservation?
    private var closingPress: (windowID: ObjectIdentifier, timestamp: TimeInterval)?
    private var needsDismiss = false
    private var pendingShow: (() -> Void)?
    private var lastAnchorRect: NSRect?
    private weak var lastWindow: NSWindow?

    weak var anchorView: NSView?
    var onDismiss: (() -> Void)?
    var onDidClose: (() -> Void)?

    var isShown: Bool { popover?.isShown == true }
    var hasWindow: Bool { anchorView?.window != nil }

    private func ensurePopover(animates: Bool) -> (popover: NSPopover, host: NSHostingController<AnyView>) {
        if let popover, let host {
            popover.animates = animates
            return (popover, host)
        }
        let host = NSHostingController(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        let popover = NSPopover()
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = animates
        popover.delegate = self
        self.host = host
        self.popover = popover
        return (popover, host)
    }

    func isReopenFromClosingClick() -> Bool {
        guard let press = closingPress else { return false }
        closingPress = nil
        guard let event = NSApp.currentEvent,
              event.type == .leftMouseDown || event.type == .leftMouseUp,
              event.window.map(ObjectIdentifier.init) == press.windowID,
              event.timestamp >= press.timestamp,
              event.timestamp - press.timestamp < 1,
              let lastAnchorRect else {
            return false
        }
        return lastAnchorRect.contains(event.locationInWindow)
    }

    func scheduleShow(_ action: @escaping @MainActor () -> Void, attempts: Int = 6) {
        pendingShow = action
        if hasWindow {
            pendingShow = nil
            action()
            return
        }
        guard attempts > 0 else {
            pendingShow = nil
            onDismiss?()
            onDidClose?()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingShow != nil else { return }
            self.scheduleShow(action, attempts: attempts - 1)
        }
    }

    func show(root: AnyView, arrowEdge: Edge, animates: Bool) {
        guard !isShown else { return }
        guard let view = anchorView, let window = view.window else {
            onDismiss?()
            onDidClose?()
            return
        }

        let (popover, host) = ensurePopover(animates: animates)
        lastWindow = window
        popover.appearance = window.effectiveAppearance
        appearanceObservation = window.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let window = self.lastWindow else { return }
                self.popover?.appearance = window.effectiveAppearance
            }
        }

        var measured = NSHostingView(rootView: root).fittingSize
        if measured.width <= 0 || measured.height <= 0 {
            measured = NSSize(width: 280, height: 160)
        }
        let size = clampedSize(for: measured, in: window)

        closingPress = nil
        fixedScrolls = measured.height > size.height
        fixedSize = size
        host.rootView = wrapped(root, fixedSize: size)
        popover.contentSize = size

        lastAnchorRect = view.convert(view.bounds, to: nil)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: Self.rectEdge(for: arrowEdge))
        needsDismiss = true
    }

    func update(_ root: AnyView) {
        guard let popover, popover.isShown, let host else { return }
        host.rootView = wrapped(root, fixedSize: fixedSize)
    }

    func close() {
        pendingShow = nil
        if let popover, popover.isShown {
            popover.performClose(nil)
        } else {
            onDidClose?()
        }
    }

    func popoverWillClose(_ notification: Notification) {
        if let event = NSApp.currentEvent, event.type == .leftMouseDown,
           let lastWindow, event.window === lastWindow,
           let lastAnchorRect, lastAnchorRect.contains(event.locationInWindow) {
            closingPress = (ObjectIdentifier(lastWindow), event.timestamp)
        } else {
            closingPress = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        appearanceObservation = nil
        if popover?.isShown != true {
            host?.rootView = AnyView(EmptyView())
        }
        if needsDismiss {
            needsDismiss = false
            onDismiss?()
        }
        onDidClose?()
    }

    private func wrapped(_ root: AnyView, fixedSize: NSSize?) -> AnyView {
        let size = fixedSize ?? popover?.contentSize ?? .zero
        if fixedScrolls {
            return AnyView(
                ScrollView { root }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: size.width, height: size.height, alignment: .top)
            )
        }
        return AnyView(
            root
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipped()
        )
    }

    private func clampedSize(for raw: CGSize, in window: NSWindow?) -> NSSize {
        let width = raw.width.rounded(.up)
        var height = raw.height.rounded(.up)
        if let visibleHeight = (window?.screen ?? NSScreen.main)?.visibleFrame.height, visibleHeight > 0 {
            height = min(height, (visibleHeight * 0.8).rounded(.down))
        }
        return NSSize(width: width, height: height)
    }

    private static func rectEdge(for edge: Edge) -> NSRectEdge {
        switch edge {
        case .top: .minY
        case .bottom: .maxY
        case .leading: .minX
        case .trailing: .maxX
        }
    }
}

// MARK: - Totem & Sidebar Brand Footer

/// Frameless monochrome totem that crossfades smoothly to its color variant on hover.
struct ColophonTotem: View {
    let monochromeAsset: String
    let colorAsset: String
    let size: CGFloat
    let isHovering: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        monochromeAsset: String,
        colorAsset: String,
        size: CGFloat,
        isHovering: Bool
    ) {
        self.monochromeAsset = monochromeAsset
        self.colorAsset = colorAsset
        self.size = size
        self.isHovering = isHovering
    }

    var body: some View {
        ZStack {
            Image(monochromeAsset)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .foregroundStyle(Theme.inkPrimary.opacity(0.84))
                .opacity(isHovering ? 0 : 1)
            Image(colorAsset)
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .opacity(isHovering ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: isHovering)
        .accessibilityHidden(true)
    }
}

/// Standalone bottom-left Settings sidebar footer button aligned with the 20pt text axis of `SettingsPageList`.
struct SettingsHushwoodFooterButton: View {
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovering = false

    init(isSelected: Bool, action: @escaping () -> Void) {
        self.isSelected = isSelected
        self.action = action
    }

    private var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.10)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
        let fillOpacity: Double = isSelected ? 0.10 : (isHovering ? 0.045 : 0)
        let foregroundOpacity: Double = isSelected ? 0.96 : (isHovering ? 0.88 : 0.56)

        Button(action: action) {
            HStack(spacing: 7) {
                Image("HushwoodBrandSeal")
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 17, height: 17)
                Image("HushwoodWordmark")
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: 12.5)
            }
            .foregroundStyle(Theme.inkPrimary.opacity(foregroundOpacity))
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if fillOpacity > 0 {
                    shape.fill(ColophonTheme.overlay(fillOpacity))
                }
            }
            .overlay {
                if isSelected && colorSchemeContrast == .increased {
                    shape.strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(hoverAnimation, value: isHovering)
        .animation(hoverAnimation, value: isSelected)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
        .padding(.leading, 12)
        .accessibilityLabel(Text(verbatim: "hushwood"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Host-Agnostic Studio Page

/// Standalone, host-agnostic Hushwood studio page shared across all Hushwood apps.
struct HushwoodStudioPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBrandHovering = false
    @State private var isContactPopoverPresented = false

    private static let websiteURL = URL(string: "https://hushwood.io/")!
    private static let emailAddress = "desk@hushwood.io"
    private static let mailtoURL = URL(string: "mailto:desk@hushwood.io")!

    fileprivate struct PeerTool: Identifiable {
        let id: String
        let name: String
        let detail: LocalizedStringKey
        let url: URL
        let monochromeAsset: String
        let colorAsset: String
    }

    private static let peerTools: [PeerTool] = [
        PeerTool(
            id: "tivano",
            name: "Tivano",
            detail: "Native macOS multi-agent workbench: let agents work, keep judgement yours",
            url: URL(string: "https://hushwood.io/tivano/")!,
            monochromeAsset: "FamilyTotemTivano",
            colorAsset: "FamilyTotemTivanoColor"
        ),
        PeerTool(
            id: "token-taken",
            name: "Token Taken",
            detail: "A styled token dashboard to see where it went, reflect, and share",
            url: URL(string: "https://hushwood.io/token-taken/")!,
            monochromeAsset: "FamilyTotemTokenTaken",
            colorAsset: "FamilyTotemTokenTakenColor"
        ),
        PeerTool(
            id: "turna",
            name: "Turna",
            detail: "Menu bar account switcher focused purely on core AI providers",
            url: URL(string: "https://hushwood.io/turna/")!,
            monochromeAsset: "FamilyTotemTurna",
            colorAsset: "FamilyTotemTurnaColor"
        ),
        PeerTool(
            id: "markode",
            name: "Markode",
            detail: "Stage edit ideas on the fly and pass them cleanly to any agent",
            url: URL(string: "https://hushwood.io/markode/")!,
            monochromeAsset: "FamilyTotemMarkode",
            colorAsset: "FamilyTotemMarkodeColor"
        ),
        PeerTool(
            id: "beread",
            name: "BeRead",
            detail: "Calm reader for the AI era, built to focus and revise with AI",
            url: URL(string: "https://hushwood.io/beread/")!,
            monochromeAsset: "FamilyTotemBeRead",
            colorAsset: "FamilyTotemBeReadColor"
        ),
        PeerTool(
            id: "haustyle",
            name: "Haustyle",
            detail: "Curate your taste as a lasting asset, and co-create with AI in it",
            url: URL(string: "https://hushwood.io/haustyle/")!,
            monochromeAsset: "FamilyTotemHaustyle",
            colorAsset: "FamilyTotemHaustyleColor"
        ),
        PeerTool(
            id: "jing",
            name: "Jing",
            detail: "An unhurried, zen-minded macOS cleaner and uninstaller",
            url: URL(string: "https://hushwood.io/jing/")!,
            monochromeAsset: "FamilyTotemJing",
            colorAsset: "FamilyTotemJingColor"
        ),
    ]

    private var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HushwoodForestBackdrop()
                .frame(maxWidth: .infinity)
                .frame(height: 104)
                .padding(.horizontal, -12)

            headerRow
                .padding(.top, -10)

            Text("An open-source studio crafting small, thoughtful tools to make everyday creation simpler and calmer.")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Theme.inkPrimary.opacity(0.78))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)

            Text("Open-source tools")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.inkSecondary.opacity(0.72))
                .padding(.top, 28)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(Self.peerTools) { tool in
                    HushwoodPeerToolRow(tool: tool) {
                        openURL(tool.url)
                    }
                }
            }
            .padding(.horizontal, -10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                openURL(Self.websiteURL)
            } label: {
                HStack(spacing: 11) {
                    Image("HushwoodBrandSeal")
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 28, height: 28)
                    Image("HushwoodWordmark")
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(height: 21)
                }
                .foregroundStyle(Theme.inkPrimary.opacity(isBrandHovering ? 1.0 : 0.90))
                .contentShape(.rect)
                .animation(hoverAnimation, value: isBrandHovering)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovering in
                guard isBrandHovering != hovering else { return }
                isBrandHovering = hovering
            }
            .help(Text(verbatim: "hushwood.io"))
            .accessibilityLabel(Text(verbatim: "hushwood"))

            Spacer(minLength: 12)

            HStack(spacing: 10) {
                ColophonSketchPillButton(
                    title: "Visit website",
                    iconAsset: "HushwoodCircleGo",
                    isActive: false,
                    sketchVariant: 0
                ) {
                    openURL(Self.websiteURL)
                }
                .help(Text(verbatim: "hushwood.io"))

                ColophonSketchPillButton(
                    title: "Contact",
                    iconAsset: "HushwoodCircleMail",
                    isActive: isContactPopoverPresented,
                    sketchVariant: 1
                ) {
                    isContactPopoverPresented.toggle()
                }
                .help(Text(verbatim: Self.emailAddress))
                .anchoredPopover(isPresented: $isContactPopoverPresented, arrowEdge: .bottom) {
                    HushwoodContactPopover(
                        emailAddress: Self.emailAddress,
                        mailtoURL: Self.mailtoURL,
                        onDismiss: { isContactPopoverPresented = false }
                    )
                }
            }
        }
    }
}

/// Transparent-ground studio action framed by a delicate hand-sketched graphite/ink loop
/// matching the pine horizon's brushwork.
private struct ColophonSketchPillButton: View {
    let title: LocalizedStringKey
    let iconAsset: String
    let isActive: Bool
    let sketchVariant: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var isHighlighted: Bool { isHovering || isActive }

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.opacity(isHighlighted ? 0.96 : 0.82))
                    .lineLimit(1)
                Image(iconAsset)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 14.5, height: 14.5)
                    .foregroundStyle(Theme.inkPrimary.opacity(isHighlighted ? 0.78 : 0.46))
                    .accessibilityHidden(true)
            }
            .padding(.leading, 13)
            .padding(.trailing, 9)
            .frame(height: 29)
            .background {
                if isHighlighted {
                    shape.fill(ColophonTheme.overlay(0.042))
                }
            }
            .overlay {
                SketchPillOutline(variant: sketchVariant, isHighlighted: isHighlighted)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHighlighted)
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
    }
}

/// Delicate double-pass hand-sketched ink loop with subtle organic wobble and tapered overlap.
private struct SketchPillOutline: View {
    let variant: Int
    let isHighlighted: Bool

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        let isIncreased = colorSchemeContrast == .increased
        let primaryInk = Theme.inkPrimary.opacity(
            isIncreased
                ? (isHighlighted ? 0.60 : 0.36)
                : (isHighlighted ? 0.44 : 0.23)
        )
        let secondaryInk = Theme.inkPrimary.opacity(
            isIncreased
                ? (isHighlighted ? 0.28 : 0.15)
                : (isHighlighted ? 0.20 : 0.09)
        )

        Canvas { context, size in
            guard size.width > 12, size.height > 12 else { return }

            let primaryPath = sketchedLoop(
                in: CGRect(origin: .zero, size: size).insetBy(dx: 1.2, dy: 1.2),
                seed: variant == 0 ? 17 : 53,
                amplitude: 0.55,
                overshoot: 0.055
            )
            let echoPath = sketchedLoop(
                in: CGRect(origin: .zero, size: size).insetBy(dx: 1.9, dy: 1.7),
                seed: variant == 0 ? 89 : 131,
                amplitude: 0.75,
                overshoot: 0.025
            )

            context.stroke(
                primaryPath,
                with: .color(primaryInk),
                style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                echoPath,
                with: .color(secondaryInk),
                style: StrokeStyle(lineWidth: 0.55, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private func sketchedLoop(
        in rect: CGRect,
        seed: Int,
        amplitude: CGFloat,
        overshoot: CGFloat
    ) -> Path {
        let r = min(rect.height * 0.5, rect.width * 0.5)
        let straight = max(0, rect.width - 2 * r)
        let arcLen = CGFloat.pi * r
        let perimeter = 2 * straight + 2 * arcLen
        guard perimeter > 1 else { return Path() }

        let steps = 56
        let total = 1.0 + overshoot
        let startOffset: CGFloat = variant == 0 ? 0.08 : 0.56
        let s = CGFloat(seed)

        func pointOnCapsule(u rawU: CGFloat) -> (CGPoint, CGPoint) {
            let u = rawU.truncatingRemainder(dividingBy: 1.0)
            var d = (u < 0 ? u + 1.0 : u) * perimeter
            let cxL = rect.minX + r
            let cxR = rect.maxX - r
            let cy = rect.midY

            if d <= straight {
                let x = cxL + d
                return (CGPoint(x: x, y: rect.minY), CGPoint(x: 0, y: -1))
            }
            d -= straight
            if d <= arcLen {
                let a = -CGFloat.pi * 0.5 + (d / arcLen) * CGFloat.pi
                return (CGPoint(x: cxR + cos(a) * r, y: cy + sin(a) * r), CGPoint(x: cos(a), y: sin(a)))
            }
            d -= arcLen
            if d <= straight {
                let x = cxR - d
                return (CGPoint(x: x, y: rect.maxY), CGPoint(x: 0, y: 1))
            }
            d -= straight
            let a = CGFloat.pi * 0.5 + (d / arcLen) * CGFloat.pi
            return (CGPoint(x: cxL + cos(a) * r, y: cy + sin(a) * r), CGPoint(x: cos(a), y: sin(a)))
        }

        var path = Path()
        for i in 0...steps {
            let frac = CGFloat(i) / CGFloat(steps)
            let u = startOffset + frac * total
            let (pt, normal) = pointOnCapsule(u: u)
            let w1 = sin(frac * 6.28318 * 2.0 + s * 0.7) * 0.55
            let w2 = cos(frac * 6.28318 * 5.0 + s * 1.3) * 0.28
            let endLift = frac > 0.88 ? (frac - 0.88) * 3.8 : 0
            let offset = (w1 + w2) * amplitude + endLift * (variant == 0 ? 0.55 : -0.55)
            let p = CGPoint(x: pt.x + normal.x * offset, y: pt.y + normal.y * offset)
            if i == 0 {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
        }
        return path
    }
}

private struct HushwoodContactPopover: View {
    let emailAddress: String
    let mailtoURL: URL
    let onDismiss: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Studio inbox")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Theme.inkSecondary)
                Text(verbatim: emailAddress)
                    .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.inkPrimary)
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                Button("Write email") {
                    openURL(mailtoURL)
                    onDismiss()
                }
                .markodePill(.regular, role: .prominent)

                Button(didCopy ? "Copied" : "Copy address") {
                    copyAddress()
                }
                .markodePill(.regular, role: .neutral)
            }
        }
        .padding(14)
        .frame(minWidth: 248, alignment: .leading)
        .fixedSize(horizontal: true, vertical: true)
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
            didCopy = false
        }
    }

    private func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(emailAddress, forType: .string)
        didCopy = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            didCopy = false
            copyResetTask = nil
        }
    }
}

private struct HushwoodPeerToolRow: View {
    let tool: HushwoodStudioPage.PeerTool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                ColophonTotem(
                    monochromeAsset: tool.monochromeAsset,
                    colorAsset: tool.colorAsset,
                    size: 24,
                    isHovering: isHovering
                )

                Text(verbatim: tool.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(1)
                    .frame(width: 100, alignment: .leading)

                Text(tool.detail)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image("HushwoodCircleGo")
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 15, height: 15)
                    .foregroundStyle(Theme.inkPrimary.opacity(isHovering ? 0.64 : 0.18))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isHovering {
                    shape.fill(ColophonTheme.overlay(0.05))
                }
            }
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovering)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
        .help(Text(verbatim: tool.url.absoluteString.replacingOccurrences(of: "https://", with: "")))
    }
}

// MARK: - Mist Disclosure Tray & Height Reveal

/// Cardless, divider-free, shadowless settings disclosure tray shared by About Colophon sections.
struct ColophonMistDisclosureTray<Content: View>: View {
    let title: String
    let summary: String
    let isExpanded: Bool
    let onToggle: () -> Void
    private let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHeaderHovering = false

    init(
        title: String,
        summary: String = "",
        isExpanded: Bool,
        onToggle: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.summary = summary
        self.isExpanded = isExpanded
        self.onToggle = onToggle
        self.content = content
    }

    private var showsBorder: Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }

    private var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.10)
    }

    private var revealAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.20)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(alignment: .center, spacing: 12) {
                    Text(verbatim: title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 12)

                    if !summary.isEmpty {
                        Text(verbatim: summary)
                            .font(.system(size: 12.5, weight: .regular).monospacedDigit())
                            .foregroundStyle(Theme.inkSecondary.opacity(isHeaderHovering ? 0.92 : 0.78))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary.opacity(isHeaderHovering ? 0.95 : 0.65))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(revealAnimation, value: isExpanded)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                guard isHeaderHovering != hovering else { return }
                withAnimation(hoverAnimation) {
                    isHeaderHovering = hovering
                }
            }
            .onKeyPress(.leftArrow) {
                guard isExpanded else { return .ignored }
                onToggle()
                return .handled
            }
            .onKeyPress(.rightArrow) {
                guard !isExpanded else { return .ignored }
                onToggle()
                return .handled
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))

            ColophonHeightReveal(isExpanded: isExpanded, reduceMotion: reduceMotion) {
                content()
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape
                .fill(ColophonTheme.overlay(isHeaderHovering ? 0.048 : 0.032))
                .animation(hoverAnimation, value: isHeaderHovering)
        }
        .clipShape(shape)
        .overlay {
            if showsBorder {
                shape.strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
        }
    }
}

nonisolated private struct ColophonRevealLayout: Layout {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: natural.width, height: natural.height * min(max(fraction, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
    }
}

private struct ColophonHeightReveal<Content: View>: View {
    let isExpanded: Bool
    let reduceMotion: Bool
    private let content: () -> Content

    @State private var keepMountedWhileCollapsing: Bool

    init(
        isExpanded: Bool,
        reduceMotion: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isExpanded = isExpanded
        self.reduceMotion = reduceMotion
        self.content = content
        self._keepMountedWhileCollapsing = State(initialValue: isExpanded)
    }

    var body: some View {
        let shouldMount = isExpanded || (!reduceMotion && keepMountedWhileCollapsing)
        ColophonRevealLayout(fraction: isExpanded ? 1 : 0) {
            if shouldMount {
                content()
                    .allowsHitTesting(isExpanded)
                    .accessibilityHidden(!isExpanded)
                    .transition(.identity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: isExpanded)
        .onChange(of: isExpanded) { _, expanded in
            if expanded {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    keepMountedWhileCollapsing = true
                }
            } else if reduceMotion {
                keepMountedWhileCollapsing = false
            }
        }
        .task(id: isExpanded) {
            guard !isExpanded, keepMountedWhileCollapsing else { return }
            if !reduceMotion {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, !isExpanded else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                keepMountedWhileCollapsing = false
            }
        }
    }
}

// MARK: - Unified Full-Width Release Notes Stream

/// Cardless full-width release notes reading stream with a minimalist text-only underline category
/// filter bar whenever two or more structured categories are present.
struct MarkodeReleaseNotesStreamView: View {
    let digest: ReleaseNotesDigest
    let fallbackNotes: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedCategory: ReleaseNoteCategory?
    @Namespace private var filterUnderlineNamespace

    init(digest: ReleaseNotesDigest, fallbackNotes: String? = nil) {
        self.digest = digest
        self.fallbackNotes = fallbackNotes
    }

    private var showsFilterBar: Bool {
        digest.isStructuredOnly && digest.sections.count >= 2
    }

    private var visibleSections: [ReleaseNotesDigest.Section] {
        guard let selectedCategory else { return digest.sections }
        return digest.sections.filter { $0.category == selectedCategory }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if digest.isStructuredOnly {
                if showsFilterBar {
                    filterBar
                }

                VStack(alignment: .leading, spacing: 16) {
                    ForEach(visibleSections) { section in
                        categoryBlock(section, showsHeading: selectedCategory == nil)
                    }
                }
                .textSelection(.enabled)
            } else if let fallbackNotes,
                      !fallbackNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fallbackReleaseNotesView(fallbackNotes)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: digest) { _, newDigest in
            if let selectedCategory,
               !newDigest.sections.contains(where: { $0.category == selectedCategory }) {
                self.selectedCategory = nil
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 18) {
            ReleaseNotesFilterTab(
                title: "All",
                count: nil,
                isSelected: selectedCategory == nil,
                underlineNamespace: filterUnderlineNamespace
            ) {
                selectCategory(nil)
            }

            ForEach(digest.sections) { section in
                ReleaseNotesFilterTab(
                    title: categoryTitleKey(for: section.category),
                    count: section.bullets.count,
                    isSelected: selectedCategory == section.category,
                    underlineNamespace: filterUnderlineNamespace
                ) {
                    selectCategory(section.category)
                }
            }

            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(ColophonTheme.overlay(0.065))
                .frame(height: 1)
        }
    }

    private func selectCategory(_ category: ReleaseNoteCategory?) {
        if reduceMotion {
            selectedCategory = category
        } else {
            withAnimation(.snappy(duration: 0.2)) {
                selectedCategory = category
            }
        }
    }

    private func categoryBlock(
        _ section: ReleaseNotesDigest.Section,
        showsHeading: Bool
    ) -> some View {
        let tint = categoryTint(for: section.category)
        return VStack(alignment: .leading, spacing: 8) {
            if showsHeading {
                HStack(spacing: 7) {
                    Circle()
                        .fill(tint.opacity(0.85))
                        .frame(width: 5.5, height: 5.5)
                        .accessibilityHidden(true)
                    Text(categoryTitleKey(for: section.category))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary.opacity(0.90))
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(section.bullets.enumerated()), id: \.offset) { _, bullet in
                    HStack(alignment: .top, spacing: 9) {
                        Circle()
                            .fill(showsHeading ? ColophonTheme.overlay(0.28) : tint.opacity(0.75))
                            .frame(width: showsHeading ? 4 : 5.5, height: showsHeading ? 4 : 5.5)
                            .padding(.top, showsHeading ? 6.5 : 5.75)
                            .accessibilityHidden(true)

                        inlineMarkdownText(bullet)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, showsHeading ? 12.5 : 0)
                }
            }
        }
    }

    private func categoryTint(for category: ReleaseNoteCategory) -> Color {
        switch category {
        case .newFeatures:
            ColophonTheme.releaseNewFeaturesTint
        case .bugFixes:
            ColophonTheme.releaseBugFixesTint
        case .refinements:
            ColophonTheme.releaseRefinementsTint
        }
    }

    private func categoryTitleKey(for category: ReleaseNoteCategory) -> LocalizedStringKey {
        switch category {
        case .newFeatures:
            "New features"
        case .refinements:
            "Refinements"
        case .bugFixes:
            "Bug fixes"
        }
    }

    private func fallbackReleaseNotesView(_ notes: String) -> some View {
        var lines = notes.split(separator: "\n", omittingEmptySubsequences: false)
        if let heading = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let firstHeading = lines[heading].trimmingCharacters(in: .whitespaces)
            if firstHeading.hasPrefix("## Markode ") || firstHeading.hasPrefix("## [") {
                lines.remove(at: heading)
            }
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }

        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let text = line.trimmingCharacters(in: .whitespaces)
                if isMarkdownHorizontalRule(text) {
                    EmptyView()
                } else if text.hasPrefix("#### ") {
                    inlineMarkdownText(String(text.dropFirst(5)))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary)
                        .padding(.top, index == 0 ? 0 : 6)
                } else if text.hasPrefix("### ") {
                    inlineMarkdownText(String(text.dropFirst(4)))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary)
                        .padding(.top, index == 0 ? 0 : 6)
                } else if text.hasPrefix("## ") {
                    inlineMarkdownText(String(text.dropFirst(3)))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary)
                        .padding(.top, index == 0 ? 0 : 6)
                } else if let bullet = fallbackBulletText(from: text) {
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(Theme.inkTertiary)
                            .frame(width: 4, height: 4)
                            .padding(.top, 6.5)
                            .accessibilityHidden(true)
                        inlineMarkdownText(bullet)
                            .lineSpacing(3.5)
                    }
                } else if text.isEmpty {
                    Color.clear.frame(height: 4)
                } else {
                    inlineMarkdownText(text)
                        .lineSpacing(3.5)
                }
            }
        }
        .font(.system(size: 12.5, weight: .regular))
        .foregroundStyle(Theme.inkSecondary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fallbackBulletText(from text: String) -> String? {
        for prefix in ["- ", "* ", "• ", "– ", "— "] {
            if text.hasPrefix(prefix) {
                return String(text.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private func isMarkdownHorizontalRule(_ text: String) -> Bool {
        let compact = text.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private func inlineMarkdownText(_ source: String) -> Text {
        let attributed = (try? AttributedString(
            markdown: source,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )) ?? AttributedString(source)
        return Text(attributed)
    }
}

private struct ReleaseNotesFilterTab: View {
    let title: LocalizedStringKey
    let count: Int?
    let isSelected: Bool
    let underlineNamespace: Namespace.ID
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(
                        isSelected
                            ? Theme.inkPrimary
                            : (isHovering ? Theme.inkPrimary.opacity(0.84) : Theme.inkSecondary)
                    )
                if let count {
                    Text(verbatim: "\(count)")
                        .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary.opacity(isSelected ? 0.78 : 0.52))
                }
            }
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Theme.inkPrimary.opacity(0.86))
                        .frame(height: 1.5)
                        .matchedGeometryEffect(id: "releaseNotesFilterUnderline", in: underlineNamespace)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            if reduceMotion {
                isHovering = hovering
            } else {
                withAnimation(.easeOut(duration: 0.10)) {
                    isHovering = hovering
                }
            }
        }
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Update Channel Segment Control

struct UpdateChannelSegmentControl: View {
    @Binding var selection: UpdateChannel

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var segmentNamespace

    private var activeFill: Color {
        if reduceTransparency {
            return Theme.cardSurface
        }
        return colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.92)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(UpdateChannel.allCases) { channel in
                let isSelected = selection == channel
                Button {
                    guard selection != channel else { return }
                    if reduceMotion {
                        selection = channel
                    } else {
                        withAnimation(.snappy(duration: 0.2)) {
                            selection = channel
                        }
                    }
                } label: {
                    Text(verbatim: channel.displayName)
                        .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Theme.inkPrimary : Theme.inkSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(activeFill)
                                    .shadow(
                                        color: colorScheme == .dark || reduceTransparency ? .clear : Color.black.opacity(0.08),
                                        radius: 2,
                                        x: 0,
                                        y: 1
                                    )
                                    .overlay {
                                        if reduceTransparency {
                                            Capsule(style: .continuous)
                                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                                        }
                                    }
                                    .matchedGeometryEffect(id: "updateChannelActiveSegment", in: segmentNamespace)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(2.5)
        .background {
            Capsule(style: .continuous)
                .fill(ColophonTheme.overlay(0.06))
        }
        .opacity(isEnabled ? 1.0 : 0.45)
        .pointerStyle(.default)
    }
}

// MARK: - Flat Circle-Go Link

/// External link button using the flat negative-space `HushwoodCircleGo` mark.
struct CircleGoTextLink: View {
    let title: LocalizedStringKey
    let destination: URL
    private let helpKey: LocalizedStringKey?

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    init(
        _ title: LocalizedStringKey,
        destination: URL,
        help: LocalizedStringKey? = nil
    ) {
        self.title = title
        self.destination = destination
        self.helpKey = help
    }

    var body: some View {
        Button {
            openURL(destination)
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.opacity(isHovering ? 0.94 : 0.72))
                Image("HushwoodCircleGo")
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(Theme.inkPrimary.opacity(isHovering ? 0.78 : 0.46))
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovering)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
        .modifier(ColophonOptionalHelpModifier(helpKey: helpKey))
    }
}

private struct ColophonOptionalHelpModifier: ViewModifier {
    let helpKey: LocalizedStringKey?

    func body(content: Content) -> some View {
        if let helpKey {
            content.help(Text(helpKey))
        } else {
            content
        }
    }
}

// MARK: - Credits & Licenses Content

/// Divider-free license statement, open-source/framework credits grid, and bundled LICENSE popover.
struct MarkodeCreditsDisclosureContent: View {
    @State private var isLicensePopoverPresented = false

    private static let columns = Array(
        repeating: GridItem(.flexible(), spacing: 16, alignment: .topLeading),
        count: 2
    )

    private struct CreditEntry: Identifiable {
        let name: String
        let role: LocalizedStringKey

        var id: String { name }
    }

    private static let entries: [CreditEntry] = [
        CreditEntry(
            name: "AppUpdateKit",
            role: "In-app update checking, verification, and installation"
        ),
        CreditEntry(
            name: "ScreenCaptureKit",
            role: "Freeze-frame display capture"
        ),
        CreditEntry(
            name: "SwiftUI & AppKit",
            role: "Native macOS window, tray, and overlay interface"
        ),
        CreditEntry(
            name: "Vision",
            role: "On-device OCR for nearby context"
        ),
    ]

    private static let bundledLicenseText: String = {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "The LICENSE file is missing from this copy of the app.")
        }
        return unwrappedLicense(raw)
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("License")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Theme.inkSecondary)
                    Text(verbatim: "MIT + NO CLAUDE License (MITNC-1.0)")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary)
                    Text("Markode is open-source software crafted by Hushwood Studio under the MITNC-1.0 license.")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                Button("View") {
                    isLicensePopoverPresented.toggle()
                }
                .markodePill(.regular, role: .neutral)
                .anchoredPopover(isPresented: $isLicensePopoverPresented, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: "Markode")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.inkPrimary)

                            Text(verbatim: Self.bundledLicenseText)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Theme.inkSecondary)
                                .lineSpacing(3.5)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: 480, height: 440)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 10) {
                    ForEach(Self.entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: entry.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Theme.inkPrimary)
                            Text(entry.role)
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(Theme.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Text("Zero third-party runtime dependencies. Captured frames and crops remain strictly local on this Mac.")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func unwrappedLicense(_ text: String) -> String {
        func standsAlone(_ line: Substring) -> Bool {
            let trimmed = line.drop(while: { $0 == " " })
            if trimmed.isEmpty || line.hasPrefix("  ") || line.hasPrefix("\t") { return true }
            if trimmed.hasPrefix("#") || trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ")
                || trimmed.hasPrefix("Copyright") || trimmed.hasPrefix("SPDX-") {
                return true
            }
            if trimmed.allSatisfy({ $0 == "-" || $0 == "=" || $0 == "_" }) { return true }
            if let dot = trimmed.firstIndex(of: "."),
               dot > trimmed.startIndex,
               trimmed[..<dot].allSatisfy(\.isNumber) {
                return true
            }
            return false
        }

        func closes(_ line: Substring) -> Bool {
            let trimmed = line.drop(while: { $0 == " " })
            return trimmed.isEmpty
                || trimmed.hasPrefix("#")
                || trimmed.hasPrefix("SPDX-")
                || trimmed.allSatisfy({ $0 == "-" || $0 == "=" || $0 == "_" })
        }

        var out: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let last = out.last, !standsAlone(line), !closes(Substring(last)) {
                out[out.count - 1] = last + " " + line
            } else {
                out.append(String(line))
            }
        }
        return out.joined(separator: "\n")
    }
}
