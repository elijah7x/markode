import Foundation

/// How Markode delivers a draft into a non-Tivano target application.
public enum AgentPasteMode: String, Codable, Hashable, Sendable, CaseIterable {
    case richDraft
    case terminalText
}

/// Curated metadata for a known agent or terminal application.
public struct KnownAgent: Hashable, Sendable {
    public let bundleID: String
    public let displayName: String
    public let pasteMode: AgentPasteMode
    public let isTerminal: Bool

    public init(
        bundleID: String,
        displayName: String,
        pasteMode: AgentPasteMode,
        isTerminal: Bool
    ) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.pasteMode = pasteMode
        self.isTerminal = isTerminal
    }
}

/// Curated catalog of known coding agents, chat apps, and terminals.
public enum AgentCatalog {
    /// Known agents in priority order: GUI rich-draft apps first, then terminals.
    public static let all: [KnownAgent] = [
        // GUI richDraft targets
        KnownAgent(
            bundleID: "com.todesktop.230313mzl4w4u92",
            displayName: "Cursor",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.anthropic.claudefordesktop",
            displayName: "Claude",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.openai.codex",
            displayName: "ChatGPT",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.openai.chat",
            displayName: "ChatGPT",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.google.antigravity",
            displayName: "Antigravity",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.google.Antigravity",
            displayName: "Antigravity",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.exafunction.windsurf",
            displayName: "Windsurf",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "dev.zed.Zed",
            displayName: "Zed",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "dev.zed.Zed-Preview",
            displayName: "Zed Preview",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.microsoft.VSCode",
            displayName: "Visual Studio Code",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.microsoft.VSCodeInsiders",
            displayName: "Visual Studio Code Insiders",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "com.trae.app",
            displayName: "Trae",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "cn.trae.app",
            displayName: "Trae",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "dev.zcode.app",
            displayName: "ZCode",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "ai.opencode.desktop",
            displayName: "OpenCode",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        KnownAgent(
            bundleID: "sh.opencode.desktop",
            displayName: "OpenCode",
            pasteMode: .richDraft,
            isTerminal: false
        ),
        // Terminal text targets
        KnownAgent(
            bundleID: "com.superlogical.rex",
            displayName: "Rex",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "com.mitchellh.ghostty",
            displayName: "Ghostty",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "com.googlecode.iterm2",
            displayName: "iTerm2",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "com.apple.Terminal",
            displayName: "Terminal",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "dev.warp.Warp-Stable",
            displayName: "Warp",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "dev.warp.Warp",
            displayName: "Warp",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "com.github.wez.wezterm",
            displayName: "WezTerm",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "net.kovidgoyal.kitty",
            displayName: "Kitty",
            pasteMode: .terminalText,
            isTerminal: true
        ),
        KnownAgent(
            bundleID: "org.alacritty",
            displayName: "Alacritty",
            pasteMode: .terminalText,
            isTerminal: true
        ),
    ]

    private static let tivanoBundleIDs: Set<String> = [
        "dev.tivano.tivano",
        "dev.tivano.tivano.preview",
        "dev.tivano.tivano.dev",
    ]

    private static let excludedBundleIDs: Set<String> = [
        "dev.tivano.markode",
        "com.anthropic.claude-code-url-handler",
        "com.steipete.codexbar",
    ]

    /// Matches a bundle identifier case-insensitively, preferring an exact-case entry when present.
    public static func match(bundleID: String) -> KnownAgent? {
        if let exact = all.first(where: { $0.bundleID == bundleID }) {
            return exact
        }
        let normalized = bundleID.lowercased()
        return all.first { $0.bundleID.lowercased() == normalized }
    }

    public static func defaultPasteMode(forBundleID bundleID: String) -> AgentPasteMode {
        match(bundleID: bundleID)?.pasteMode ?? .richDraft
    }

    public static func isTivano(bundleID: String) -> Bool {
        tivanoBundleIDs.contains(bundleID.lowercased())
    }

    public static func isExcluded(bundleID: String) -> Bool {
        excludedBundleIDs.contains(bundleID.lowercased())
    }
}

/// Destination for a Markode delivery: Tivano's native draft channel or another macOS app.
public enum DeliveryTarget: Codable, Hashable, Identifiable, Sendable {
    case tivano
    case application(bundleID: String, displayName: String, pasteMode: AgentPasteMode)

    private enum Kind: String, Codable {
        case tivano
        case application
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case bundleID
        case displayName
        case pasteMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .tivano:
            self = .tivano
        case .application:
            let bundleID = try container.decode(String.self, forKey: .bundleID)
            let displayName = try container.decode(String.self, forKey: .displayName)
            let pasteMode = try container.decode(AgentPasteMode.self, forKey: .pasteMode)
            self = .application(bundleID: bundleID, displayName: displayName, pasteMode: pasteMode)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .tivano:
            try container.encode(Kind.tivano, forKey: .kind)
        case let .application(bundleID, displayName, pasteMode):
            try container.encode(Kind.application, forKey: .kind)
            try container.encode(bundleID, forKey: .bundleID)
            try container.encode(displayName, forKey: .displayName)
            try container.encode(pasteMode, forKey: .pasteMode)
        }
    }

    public var id: String {
        switch self {
        case .tivano:
            "tivano"
        case let .application(bundleID, _, _):
            bundleID.lowercased()
        }
    }

    public var isTivano: Bool {
        switch self {
        case .tivano:
            true
        case .application:
            false
        }
    }

    public var displayName: String {
        switch self {
        case .tivano:
            "Tivano"
        case let .application(_, displayName, _):
            displayName
        }
    }

    public var bundleID: String? {
        switch self {
        case .tivano:
            nil
        case let .application(bundleID, _, _):
            bundleID
        }
    }

    public var pasteMode: AgentPasteMode? {
        switch self {
        case .tivano:
            nil
        case let .application(_, _, pasteMode):
            pasteMode
        }
    }

    public var requiresAccessibility: Bool {
        !isTivano
    }

    public var attachmentBudget: Int {
        switch self {
        case .tivano:
            8
        case let .application(_, _, pasteMode):
            switch pasteMode {
            case .richDraft:
                8
            case .terminalText:
                0
            }
        }
    }
}

/// Normalized front-window context shown to confirm where a pasted draft will land.
public struct TargetContextSummary: Equatable, Sendable {
    public var windowTitle: String?
    public var conversationTitle: String?
    public var inputHint: String?

    public init(
        windowTitle: String? = nil,
        conversationTitle: String? = nil,
        inputHint: String? = nil
    ) {
        self.windowTitle = windowTitle
        self.conversationTitle = conversationTitle
        self.inputHint = inputHint
    }
}

/// Cleans and deduplicates raw window/conversation/input metadata from target inspection.
public enum WindowContextParser {
    public static let maxInputHintLength = 80

    public static func normalize(
        appName: String,
        windowTitle: String?,
        conversationTitle: String?,
        inputHint: String?
    ) -> TargetContextSummary {
        let cleanedAppName = clean(appName)
        let cleanedWindowTitle = clean(windowTitle)
        let cleanedConversationTitle = clean(conversationTitle)
        let cleanedInputHint = clean(inputHint)

        let resolvedWindowTitle: String?
        if let title = cleanedWindowTitle, !equalsIgnoreCase(title, cleanedAppName) {
            resolvedWindowTitle = title
        } else {
            resolvedWindowTitle = nil
        }

        let resolvedConversationTitle: String?
        if let title = cleanedConversationTitle,
           !equalsIgnoreCase(title, cleanedAppName),
           !equalsIgnoreCase(title, resolvedWindowTitle),
           !(resolvedWindowTitle.map { isVerbatimSubstring(title, of: $0) } ?? false)
        {
            resolvedConversationTitle = title
        } else {
            resolvedConversationTitle = nil
        }

        let resolvedInputHint: String?
        if let hint = cleanedInputHint,
           !equalsIgnoreCase(hint, cleanedAppName),
           !equalsIgnoreCase(hint, resolvedWindowTitle),
           !equalsIgnoreCase(hint, resolvedConversationTitle),
           !equalsIgnoreCase(hint, cleanedConversationTitle)
        {
            resolvedInputHint = truncate(hint, maxLength: maxInputHintLength)
        } else {
            resolvedInputHint = nil
        }

        return TargetContextSummary(
            windowTitle: resolvedWindowTitle,
            conversationTitle: resolvedConversationTitle,
            inputHint: resolvedInputHint
        )
    }

    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func equalsIgnoreCase(_ lhs: String, _ rhs: String?) -> Bool {
        guard let rhs else { return false }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    private static func isVerbatimSubstring(_ needle: String, of haystack: String) -> Bool {
        guard !needle.isEmpty, !haystack.isEmpty else { return false }
        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex,
              let range = haystack.range(
                  of: needle,
                  options: [.caseInsensitive],
                  range: searchStart..<haystack.endIndex
              )
        {
            let leftOK = range.lowerBound == haystack.startIndex
                || !isASCIIWordCharacter(haystack[haystack.index(before: range.lowerBound)])
                || !isASCIIWordCharacter(needle[needle.startIndex])
            let rightOK = range.upperBound == haystack.endIndex
                || !isASCIIWordCharacter(haystack[range.upperBound])
                || !isASCIIWordCharacter(needle[needle.index(before: needle.endIndex)])
            if leftOK && rightOK {
                return true
            }
            searchStart = haystack.index(after: range.lowerBound)
        }
        return false
    }

    private static func isASCIIWordCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
    }

    private static func truncate(_ text: String, maxLength: Int) -> String {
        guard maxLength > 0 else { return "" }
        guard text.count > maxLength else { return text }
        if maxLength == 1 { return "…" }

        let limit = maxLength - 1
        let cutIndex = text.index(text.startIndex, offsetBy: limit)
        let rawPrefix = text[..<cutIndex]
        let nextChar = text[cutIndex]

        let truncatedPrefix: Substring
        if nextChar.isWhitespace {
            truncatedPrefix = rawPrefix
        } else if let lastSpace = rawPrefix.lastIndex(where: \.isWhitespace) {
            let wordBoundaryPrefix = rawPrefix[..<lastSpace]
            if wordBoundaryPrefix.count >= limit / 2 {
                truncatedPrefix = wordBoundaryPrefix
            } else {
                truncatedPrefix = rawPrefix
            }
        } else {
            truncatedPrefix = rawPrefix
        }

        return "\(trimmedTrailingWhitespace(truncatedPrefix))…"
    }

    private static func trimmedTrailingWhitespace(_ text: Substring) -> Substring {
        var end = text.endIndex
        while end > text.startIndex {
            let prev = text.index(before: end)
            if text[prev].isWhitespace {
                end = prev
            } else {
                break
            }
        }
        return text[..<end]
    }
}
