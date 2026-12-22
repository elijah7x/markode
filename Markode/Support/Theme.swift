import AppKit
import MarkodeCore
import SwiftUI

enum Theme {
    private nonisolated static func rgba(
        _ hex: UInt32,
        alpha: CGFloat = 1.0
    ) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        (
            CGFloat((hex >> 16) & 0xFF) / 255.0,
            CGFloat((hex >> 8) & 0xFF) / 255.0,
            CGFloat(hex & 0xFF) / 255.0,
            alpha
        )
    }

    private nonisolated static func adaptiveNSColor(
        light: (CGFloat, CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat, CGFloat),
        highContrastLight: (CGFloat, CGFloat, CGFloat, CGFloat)? = nil,
        highContrastDark: (CGFloat, CGFloat, CGFloat, CGFloat)? = nil
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .aqua,
                .darkAqua,
                .accessibilityHighContrastAqua,
                .accessibilityHighContrastDarkAqua,
            ])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let isHighContrast = match == .accessibilityHighContrastAqua
                || match == .accessibilityHighContrastDarkAqua
            let rgba: (CGFloat, CGFloat, CGFloat, CGFloat)
            if isHighContrast {
                rgba = isDark ? (highContrastDark ?? dark) : (highContrastLight ?? light)
            } else {
                rgba = isDark ? dark : light
            }
            return NSColor(srgbRed: rgba.0, green: rgba.1, blue: rgba.2, alpha: rgba.3)
        }
    }

    private nonisolated static func adaptive(
        light: (CGFloat, CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat, CGFloat),
        highContrastLight: (CGFloat, CGFloat, CGFloat, CGFloat)? = nil,
        highContrastDark: (CGFloat, CGFloat, CGFloat, CGFloat)? = nil
    ) -> Color {
        Color(
            nsColor: adaptiveNSColor(
                light: light,
                dark: dark,
                highContrastLight: highContrastLight,
                highContrastDark: highContrastDark
            )
        )
    }

    // MARK: - Surfaces

    static let canvas = adaptive(light: rgba(0xF7F7F8), dark: rgba(0x141519))
    static let settingsTrayFill = adaptive(
        light: rgba(0x131D2B, alpha: 0.036),
        dark: rgba(0xFFFFFF, alpha: 0.046)
    )
    static let traySurface = adaptive(light: rgba(0xFFFFFF), dark: rgba(0x1E2128))
    static let cardSurface = adaptive(
        light: rgba(0x131D2B, alpha: 0.034),
        dark: rgba(0xFFFFFF, alpha: 0.044)
    )
    static let cardHover = adaptive(
        light: rgba(0x131D2B, alpha: 0.056),
        dark: rgba(0xFFFFFF, alpha: 0.070)
    )
    static let wellSurface = adaptive(
        light: rgba(0x131D2B, alpha: 0.042),
        dark: rgba(0x000000, alpha: 0.24)
    )

    // MARK: - Controls & Hairlines

    static let controlFill = adaptive(
        light: rgba(0x131D2B, alpha: 0.055),
        dark: rgba(0xFFFFFF, alpha: 0.068)
    )
    static let controlHover = adaptive(
        light: rgba(0x131D2B, alpha: 0.092),
        dark: rgba(0xFFFFFF, alpha: 0.11)
    )
    static let controlActive = adaptive(
        light: rgba(0x131D2B, alpha: 0.135),
        dark: rgba(0xFFFFFF, alpha: 0.155)
    )
    static let hairline = adaptive(
        light: rgba(0x131D2B, alpha: 0.075),
        dark: rgba(0xFFFFFF, alpha: 0.085),
        highContrastLight: rgba(0x131D2B, alpha: 0.24),
        highContrastDark: rgba(0xFFFFFF, alpha: 0.28)
    )
    static let hairlineStrong = adaptive(
        light: rgba(0x131D2B, alpha: 0.15),
        dark: rgba(0xFFFFFF, alpha: 0.16),
        highContrastLight: rgba(0x131D2B, alpha: 0.38),
        highContrastDark: rgba(0xFFFFFF, alpha: 0.42)
    )

    // MARK: - Ink

    static let inkPrimary = adaptive(light: rgba(0x171A20), dark: rgba(0xEFF1F5))
    static let inkSecondary = adaptive(light: rgba(0x525B6A), dark: rgba(0x9CA3B0))
    static let inkTertiary = adaptive(light: rgba(0x5E6778), dark: rgba(0x8A93A3))

    // MARK: - Accents & Semantic

    static let accent = adaptive(light: rgba(0x2F74D8), dark: rgba(0x589FF0))
    static let accentHover = adaptive(light: rgba(0x2563BE), dark: rgba(0x6EADFA))
    static let accentSoft = adaptive(
        light: rgba(0x2F74D8, alpha: 0.10),
        dark: rgba(0x589FF0, alpha: 0.15)
    )
    static let onAccent = adaptive(light: rgba(0xFFFFFF), dark: rgba(0x0B1526))

    // Hover-only and explicit confirmation destructive tokens (.destructiveOnHover / .dangerConfirm).
    static let danger = adaptive(light: rgba(0xC43E34), dark: rgba(0xE2665B))
    static let dangerConfirmFill = adaptive(light: rgba(0xC43E34), dark: rgba(0xC94137))
    static let dangerSoft = adaptive(
        light: rgba(0xC43E34, alpha: 0.11),
        dark: rgba(0xE2665B, alpha: 0.15)
    )

    static let statusReady = adaptive(light: rgba(0x2F74D8), dark: rgba(0x589FF0))
    static let statusWarning = adaptive(light: rgba(0xB87428), dark: rgba(0xDAA054))
    static let statusWarningOnAccent = adaptive(light: rgba(0xF5BE58), dark: rgba(0xF0B243))
    static let statusNeutral = adaptive(light: rgba(0x7A8494), dark: rgba(0x7C8594))

    static let overlayHUD = Color(
        red: 0x17 / 255.0,
        green: 0x1C / 255.0,
        blue: 0x26 / 255.0
    )
    static let badgeFill = Color(
        red: Double(0x17) / 255.0,
        green: Double(0x1C) / 255.0,
        blue: Double(0x26) / 255.0
    ).opacity(0.78)

    // MARK: - Layout Constants

    static let radiusTray: CGFloat = 16
    static let radiusCard: CGFloat = 16
    static let radiusWell: CGFloat = 10
    static let radiusControl: CGFloat = 8
    static let radiusRow: CGFloat = 7

    // MARK: - Tivano Status

    static func tivanoDotColor(for availability: TivanoAvailability) -> Color {
        switch availability {
        case .unknown:
            statusNeutral
        case .notRunning, .unsupported:
            statusWarning
        case .ready:
            statusReady
        }
    }

    static func tivanoStatusLabel(for availability: TivanoAvailability) -> String {
        switch availability {
        case .unknown:
            String(localized: "Checking Tivano…")
        case .notRunning:
            String(localized: "Not running")
        case .unsupported(let edition):
            String(localized: "\(edition.displayName) (no draft support)")
        case .ready(let edition):
            String(localized: "Connected to \(edition.displayName)")
        }
    }
}

// MARK: - Messenger Swallow Icon

enum SwallowIcon {
    struct SwallowMarkShape: Shape {
        nonisolated func path(in rect: CGRect) -> Path {
            Path(SwallowIcon.cgPath(in: rect))
        }
    }

    static func menuBarTemplateImage(size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else {
                return false
            }
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(SwallowIcon.cgPath(in: rect))
            ctx.fillPath()
            ctx.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }

    private nonisolated static func cgPath(in rect: CGRect) -> CGPath {
        let side = min(rect.width, rect.height)
        let originX = rect.midX - side / 2
        let originY = rect.midY - side / 2
        let scale = side / 310.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: originX + (x - 98.0) * scale,
                y: originY + (y - 100.0) * scale
            )
        }

        let path = CGMutablePath()

        // Swallow body with forked tail (clockwise in top-down space).
        path.move(to: pt(266, 166))
        path.addCurve(
            to: pt(304, 202),
            control1: pt(290, 166),
            control2: pt(304, 182)
        )
        path.addCurve(
            to: pt(242, 304),
            control1: pt(304, 240),
            control2: pt(282, 280)
        )
        path.addCurve(
            to: pt(138, 378),
            control1: pt(216, 320),
            control2: pt(182, 344)
        )
        path.addCurve(
            to: pt(128, 370),
            control1: pt(131, 383),
            control2: pt(124, 378)
        )
        path.addLine(to: pt(176, 304))
        path.addLine(to: pt(114, 332))
        path.addCurve(
            to: pt(106, 322),
            control1: pt(106, 335),
            control2: pt(101, 329)
        )
        path.addCurve(
            to: pt(224, 188),
            control1: pt(138, 286),
            control2: pt(178, 242)
        )
        path.addCurve(
            to: pt(266, 166),
            control1: pt(238, 172),
            control2: pt(252, 166)
        )
        path.closeSubpath()

        // Swept upper wing (same clockwise winding for clean non-zero union with body).
        path.move(to: pt(238, 206))
        path.addCurve(
            to: pt(246, 258),
            control1: pt(250, 220),
            control2: pt(254, 238)
        )
        path.addCurve(
            to: pt(214, 268),
            control1: pt(240, 272),
            control2: pt(224, 276)
        )
        path.addCurve(
            to: pt(126, 142),
            control1: pt(174, 234),
            control2: pt(148, 186)
        )
        path.addCurve(
            to: pt(134, 128),
            control1: pt(121, 134),
            control2: pt(125, 126)
        )
        path.addCurve(
            to: pt(238, 206),
            control1: pt(174, 138),
            control2: pt(214, 166)
        )
        path.closeSubpath()

        // Pointed beak facing right.
        path.move(to: pt(294, 189))
        path.addLine(to: pt(332, 203))
        path.addLine(to: pt(292, 215))
        path.closeSubpath()

        // Tiny tilted note slip carried near the beak.
        let slipWidth = 56.0 * scale
        let slipHeight = 40.0 * scale
        let slipRadius = 8.0 * scale
        let slipRect = CGRect(
            x: -slipWidth / 2,
            y: -slipHeight / 2,
            width: slipWidth,
            height: slipHeight
        )
        let slipPath = CGPath(
            roundedRect: slipRect,
            cornerWidth: slipRadius,
            cornerHeight: slipRadius,
            transform: nil
        )
        let slipCenter = pt(373, 208)
        let slipTransform = CGAffineTransform(translationX: slipCenter.x, y: slipCenter.y)
            .rotated(by: 10.0 * .pi / 180.0)
        path.addPath(slipPath, transform: slipTransform)

        return path
    }
}

// MARK: - Window Drag Helper

struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
    }
}

// MARK: - Pill Button Style

enum PillControlSize {
    case regular
    case compact

    var height: CGFloat {
        switch self {
        case .regular: 28
        case .compact: 24
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .regular: 12
        case .compact: 10
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .regular: 12.5
        case .compact: 12
        }
    }
}

enum PillControlRole {
    case neutral
    case prominent
    case destructiveOnHover
    case dangerConfirm
}

struct MarkodePillButtonStyle: ButtonStyle {
    let size: PillControlSize
    let role: PillControlRole

    init(size: PillControlSize = .regular, role: PillControlRole = .neutral) {
        self.size = size
        self.role = role
    }

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, size: size, role: role)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let size: PillControlSize
        let role: PillControlRole

        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var colorSchemeContrast

        private var activeHover: Bool {
            isHovering && isEnabled
        }

        private var activePress: Bool {
            configuration.isPressed && isEnabled
        }

        private var backgroundColor: Color {
            switch role {
            case .neutral:
                if activePress {
                    Theme.controlActive
                } else if activeHover {
                    Theme.controlHover
                } else {
                    Theme.controlFill
                }
            case .prominent:
                (activePress || activeHover) ? Theme.accentHover : Theme.accent
            case .destructiveOnHover:
                activeHover ? Theme.dangerSoft : Theme.controlFill
            case .dangerConfirm:
                Theme.dangerConfirmFill
            }
        }

        private var foregroundColor: Color {
            switch role {
            case .neutral:
                Theme.inkPrimary
            case .prominent:
                Theme.onAccent
            case .destructiveOnHover:
                activeHover ? Theme.danger : Theme.inkPrimary
            case .dangerConfirm:
                .white
            }
        }

        private var borderColor: Color? {
            switch role {
            case .neutral:
                colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline
            case .destructiveOnHover:
                activeHover
                    ? Theme.danger.opacity(colorSchemeContrast == .increased ? 0.5 : 0.3)
                    : (colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline)
            case .prominent, .dangerConfirm:
                nil
            }
        }

        var body: some View {
            configuration.label
                .font(.system(size: size.fontSize, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, size.horizontalPadding)
                .frame(height: size.height)
                .background(backgroundColor, in: Capsule(style: .continuous))
                .overlay {
                    if let borderColor {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                borderColor,
                                lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                            )
                    }
                }
                .contentShape(Capsule(style: .continuous))
                .scaleEffect(activePress && !reduceMotion ? 0.97 : 1.0)
                .opacity(isEnabled ? 1.0 : 0.42)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovering in
                    isHovering = hovering
                }
        }
    }
}

extension View {
    func markodePill(
        _ size: PillControlSize = .regular,
        role: PillControlRole = .neutral
    ) -> some View {
        buttonStyle(MarkodePillButtonStyle(size: size, role: role))
    }
}

// MARK: - Icon Button

struct MarkodeIconButton: View {
    let systemName: String
    let size: CGFloat
    let isActive: Bool
    let help: String?
    let accessibilityValue: String?
    let action: () -> Void

    init(
        systemName: String,
        size: CGFloat = 28,
        isActive: Bool = false,
        help: String? = nil,
        accessibilityValue: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.size = size
        self.isActive = isActive
        self.help = help
        self.accessibilityValue = accessibilityValue
        self.action = action
    }

    var body: some View {
        let base = Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(IconCircleButtonStyle(size: size, isActive: isActive))

        if let help, let accessibilityValue {
            base
                .help(help)
                .accessibilityLabel(Text(help))
                .accessibilityValue(Text(accessibilityValue))
        } else if let help {
            base
                .help(help)
                .accessibilityLabel(Text(help))
        } else if let accessibilityValue {
            base
                .accessibilityValue(Text(accessibilityValue))
        } else {
            base
        }
    }

    private struct IconCircleButtonStyle: ButtonStyle {
        let size: CGFloat
        let isActive: Bool

        func makeBody(configuration: Configuration) -> some View {
            IconBody(configuration: configuration, size: size, isActive: isActive)
        }

        private struct IconBody: View {
            let configuration: Configuration
            let size: CGFloat
            let isActive: Bool

            @State private var isHovering = false
            @Environment(\.isEnabled) private var isEnabled
            @Environment(\.accessibilityReduceMotion) private var reduceMotion

            private var activeHover: Bool {
                isHovering && isEnabled
            }

            private var backgroundColor: Color {
                if isActive {
                    Theme.controlActive
                } else if activeHover {
                    Theme.controlHover
                } else {
                    .clear
                }
            }

            var body: some View {
                configuration.label
                    .foregroundStyle(
                        (activeHover || isActive) ? Theme.inkPrimary : Theme.inkSecondary
                    )
                    .frame(width: size, height: size)
                    .background(backgroundColor, in: Circle())
                    .contentShape(Circle())
                    .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.94 : 1.0)
                    .opacity(isEnabled ? 1.0 : 0.42)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
                    .onHover { hovering in
                        isHovering = hovering
                    }
            }
        }
    }
}

// MARK: - Switch Toggle Style

struct MarkodeSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        SwitchBody(configuration: configuration)
    }

    private struct SwitchBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var colorSchemeContrast

        var body: some View {
            HStack(spacing: 8) {
                configuration.label

                Button {
                    if reduceMotion {
                        configuration.isOn.toggle()
                    } else {
                        withAnimation(.snappy(duration: 0.18)) {
                            configuration.isOn.toggle()
                        }
                    }
                } label: {
                    ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule()
                            .fill(configuration.isOn ? Theme.accent : Theme.controlActive)
                            .frame(width: 38, height: 22)
                            .overlay {
                                if !configuration.isOn && colorSchemeContrast == .increased {
                                    Capsule()
                                        .strokeBorder(Theme.hairlineStrong, lineWidth: 1)
                                }
                            }

                        Circle()
                            .fill(Color.white)
                            .frame(width: 18, height: 18)
                            .shadow(color: Color.black.opacity(0.16), radius: 1.5, y: 1)
                            .padding(2)
                    }
                    .contentShape(Capsule())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isOn)
                }
                .buttonStyle(.plain)
                .opacity(isEnabled ? 1.0 : 0.42)
                .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
            }
        }
    }
}

// MARK: - Segmented Control

struct MarkodeSegmentedControl<Option: Hashable, Label: View>: View {
    @Binding var selection: Option
    let options: [Option]
    let label: (Option) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var segmentNamespace
    @State private var hoveredOption: Option?

    init(
        selection: Binding<Option>,
        options: [Option],
        @ViewBuilder label: @escaping (Option) -> Label
    ) {
        self._selection = selection
        self.options = options
        self.label = label
    }

    init(
        options: [Option],
        selection: Binding<Option>,
        @ViewBuilder label: @escaping (Option) -> Label
    ) {
        self._selection = selection
        self.options = options
        self.label = label
    }

    private var showsRailBorder: Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }

    private var selectionAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.14)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                segmentButton(for: option)
            }
        }
        .padding(2)
        .frame(height: 28)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.controlFill)
        )
        .overlay {
            if showsRailBorder {
                Capsule(style: .continuous)
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                    )
                    .allowsHitTesting(false)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .opacity(isEnabled ? 1.0 : 0.45)
        .animation(selectionAnimation, value: selection)
    }

    private func segmentButton(for option: Option) -> some View {
        let isSelected = selection == option
        let isHovered = hoveredOption == option && isEnabled

        return Button {
            guard selection != option else { return }
            if let selectionAnimation {
                withAnimation(selectionAnimation) {
                    selection = option
                }
            } else {
                selection = option
            }
        } label: {
            label(option)
                .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected || isHovered ? Theme.inkPrimary : Theme.inkSecondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(Theme.traySurface)
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                                    )
                            }
                            .matchedGeometryEffect(id: "markodeActiveSegment", in: segmentNamespace)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredOption = option
            } else if hoveredOption == option {
                hoveredOption = nil
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovered)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Card, Section & Row Layout

struct MarkodeSection<Content: View>: View {
    let title: LocalizedStringKey?
    let footerView: Text?
    let content: Content

    init(
        _ title: LocalizedStringKey? = nil,
        footer: LocalizedStringKey? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.footerView = footer.map { Text($0) }
        self.content = content()
    }

    init(
        _ title: LocalizedStringKey? = nil,
        verbatimFooter: String,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.footerView = Text(verbatim: verbatimFooter)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(.leading, 2)
            }

            MarkodeCard {
                content
            }

            if let footerView {
                footerView
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(.leading, 2)
            }
        }
    }
}

struct MarkodeCard<Content: View>: View {
    let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    private var showsBorder: Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)

        VStack(spacing: 0) {
            content
        }
        .background(shape.fill(Theme.settingsTrayFill))
        .clipShape(shape)
        .overlay {
            if showsBorder {
                shape
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}

struct MarkodeRow<Trailing: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let showDivider: Bool
    let trailing: Trailing

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        showDivider: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.showDivider = showDivider
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            trailing
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) {
            if showDivider {
                Rectangle()
                    .fill(colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline)
                    .frame(height: colorSchemeContrast == .increased ? 1 : 0.5)
                    .padding(.leading, 16)
            }
        }
    }
}

// MARK: - Menu Picker

struct MarkodeMenuPicker<Option: Hashable>: View {
    @Binding var selection: Option
    let options: [Option]
    let label: (Option) -> String

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(
        selection: Binding<Option>,
        options: [Option],
        label: @escaping (Option) -> String
    ) {
        self._selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection {
                        Label(label(option), systemImage: "checkmark")
                    } else {
                        Text(label(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(label(selection))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                Capsule()
                    .fill(isHovering && isEnabled ? Theme.controlHover : Theme.controlFill)
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Theme.hairlineStrong : Theme.hairline,
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                    )
            )
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(isEnabled ? 1.0 : 0.42)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
