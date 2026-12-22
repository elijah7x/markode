import AppKit

nonisolated struct Shortcut: Codable, Hashable, Sendable {
    static let cmdBit: UInt32 = 0x0100
    static let shiftBit: UInt32 = 0x0200
    static let optionBit: UInt32 = 0x0800
    static let controlBit: UInt32 = 0x1000

    static let defaultMark = Shortcut(
        keyCode: 46,
        modifiers: controlBit | optionBit,
        keyLabel: "M"
    )

    var keyCode: UInt32
    var modifiers: UInt32
    var keyLabel: String

    init(keyCode: UInt32, modifiers: UInt32, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    var displayString: String {
        var result = ""
        if (modifiers & Self.controlBit) != 0 { result.append("⌃") }
        if (modifiers & Self.optionBit) != 0 { result.append("⌥") }
        if (modifiers & Self.shiftBit) != 0 { result.append("⇧") }
        if (modifiers & Self.cmdBit) != 0 { result.append("⌘") }
        // Persisted shortcuts may still have the old English key names.
        result.append(Self.specialKeyLabels[keyCode] ?? keyLabel)
        return result
    }

    var newCaptureTitle: String {
        String(localized: "New Capture (\(displayString))")
    }

    @MainActor
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasPrimaryModifier = flags.contains(.command)
            || flags.contains(.option)
            || flags.contains(.control)
        guard hasPrimaryModifier else {
            return nil
        }

        let code = UInt32(event.keyCode)
        if Self.modifierOnlyKeyCodes.contains(code) {
            return nil
        }

        let label: String
        if let special = Self.specialKeyLabels[code] {
            label = special
        } else if let raw = event.charactersIgnoringModifiers?
            .trimmingCharacters(in: .controlCharacters)
            .trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty {
            label = raw.uppercased()
        } else {
            return nil
        }

        var carbonModifiers: UInt32 = 0
        if flags.contains(.control) { carbonModifiers |= Self.controlBit }
        if flags.contains(.option) { carbonModifiers |= Self.optionBit }
        if flags.contains(.shift) { carbonModifiers |= Self.shiftBit }
        if flags.contains(.command) { carbonModifiers |= Self.cmdBit }

        self.keyCode = code
        self.modifiers = carbonModifiers
        self.keyLabel = label
    }

    private static let modifierOnlyKeyCodes: Set<UInt32> = [
        54, 55, 56, 57, 58, 59, 60, 61, 62, 63
    ]

    private static let specialKeyLabels: [UInt32: String] = [
        36: "↩",
        76: "↩",
        48: "⇥",
        49: "␣",
        51: "⌫",
        117: "⌦",
        53: "⎋",
        123: "←",
        124: "→",
        125: "↓",
        126: "↑",
        122: "F1",
        120: "F2",
        99: "F3",
        118: "F4",
        96: "F5",
        97: "F6",
        98: "F7",
        100: "F8",
        101: "F9",
        109: "F10",
        103: "F11",
        111: "F12"
    ]
}
