import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct DeliveryTargetTests {
    @Test
    func agentCatalogPriorityOrderAndCounts() {
        #expect(AgentCatalog.all.count == 25)

        let guiAgents = AgentCatalog.all.filter { !$0.isTerminal }
        let terminals = AgentCatalog.all.filter(\.isTerminal)
        #expect(guiAgents.count == 16)
        #expect(terminals.count == 9)

        #expect(guiAgents.allSatisfy { $0.pasteMode == .richDraft })
        #expect(terminals.allSatisfy { $0.pasteMode == .terminalText })

        // GUI agents precede terminals in priority order.
        let firstTerminalIndex = AgentCatalog.all.firstIndex(where: \.isTerminal)
        #expect(firstTerminalIndex == 16)
        #expect(AgentCatalog.all.first?.bundleID == "com.todesktop.230313mzl4w4u92")
        #expect(AgentCatalog.all.first?.displayName == "Cursor")
        #expect(AgentCatalog.all[16].bundleID == "com.superlogical.rex")
        #expect(AgentCatalog.all[16].displayName == "Rex")
        #expect(AgentCatalog.all.last?.bundleID == "org.alacritty")
    }

    @Test
    func agentCatalogMatchCaseInsensitivityAndDefaults() {
        let cursor = AgentCatalog.match(bundleID: "COM.TODESKTOP.230313MZL4W4U92")
        #expect(cursor?.displayName == "Cursor")
        #expect(cursor?.pasteMode == .richDraft)
        #expect(cursor?.isTerminal == false)

        let terminal = AgentCatalog.match(bundleID: "com.apple.terminal")
        #expect(terminal?.bundleID == "com.apple.Terminal")
        #expect(terminal?.displayName == "Terminal")
        #expect(terminal?.pasteMode == .terminalText)
        #expect(terminal?.isTerminal == true)

        // Both Antigravity casing variants resolve cleanly without colliding.
        #expect(AgentCatalog.match(bundleID: "com.google.antigravity")?.bundleID == "com.google.antigravity")
        #expect(AgentCatalog.match(bundleID: "com.google.Antigravity")?.bundleID == "com.google.Antigravity")
        #expect(AgentCatalog.match(bundleID: "COM.GOOGLE.ANTIGRAVITY")?.displayName == "Antigravity")

        #expect(AgentCatalog.match(bundleID: "com.unknown.app") == nil)
        #expect(AgentCatalog.match(bundleID: "") == nil)

        #expect(AgentCatalog.defaultPasteMode(forBundleID: "com.mitchellh.ghostty") == .terminalText)
        #expect(AgentCatalog.defaultPasteMode(forBundleID: "COM.SUPERLOGICAL.REX") == .terminalText)
        #expect(AgentCatalog.defaultPasteMode(forBundleID: "com.anthropic.claudefordesktop") == .richDraft)
        #expect(AgentCatalog.defaultPasteMode(forBundleID: "com.unknown.editor") == .richDraft)
    }

    @Test
    func agentCatalogTivanoAndExclusions() {
        #expect(AgentCatalog.isTivano(bundleID: "dev.tivano.Tivano"))
        #expect(AgentCatalog.isTivano(bundleID: "dev.tivano.tivano"))
        #expect(AgentCatalog.isTivano(bundleID: "DEV.TIVANO.TIVANO.PREVIEW"))
        #expect(AgentCatalog.isTivano(bundleID: "dev.tivano.Tivano.dev"))
        #expect(!AgentCatalog.isTivano(bundleID: "dev.tivano.Markode"))
        #expect(!AgentCatalog.isTivano(bundleID: "com.openai.chat"))

        #expect(AgentCatalog.isExcluded(bundleID: "dev.tivano.Markode"))
        #expect(AgentCatalog.isExcluded(bundleID: "DEV.TIVANO.MARKODE"))
        #expect(AgentCatalog.isExcluded(bundleID: "com.anthropic.claude-code-url-handler"))
        #expect(AgentCatalog.isExcluded(bundleID: "COM.ANTHROPIC.CLAUDE-CODE-URL-HANDLER"))
        #expect(AgentCatalog.isExcluded(bundleID: "com.steipete.codexbar"))
        #expect(AgentCatalog.isExcluded(bundleID: "com.steipete.CodexBar"))
        #expect(!AgentCatalog.isExcluded(bundleID: "dev.tivano.Tivano"))
        #expect(!AgentCatalog.isExcluded(bundleID: "com.anthropic.claudefordesktop"))
    }

    @Test
    func deliveryTargetComputedProperties() {
        let tivano = DeliveryTarget.tivano
        #expect(tivano.id == "tivano")
        #expect(tivano.isTivano)
        #expect(tivano.displayName == "Tivano")
        #expect(tivano.bundleID == nil)
        #expect(tivano.pasteMode == nil)
        #expect(!tivano.requiresAccessibility)
        #expect(tivano.attachmentBudget == 8)

        let vscode = DeliveryTarget.application(
            bundleID: "com.microsoft.VSCode",
            displayName: "Visual Studio Code",
            pasteMode: .richDraft
        )
        #expect(vscode.id == "com.microsoft.vscode")
        #expect(!vscode.isTivano)
        #expect(vscode.displayName == "Visual Studio Code")
        #expect(vscode.bundleID == "com.microsoft.VSCode")
        #expect(vscode.pasteMode == .richDraft)
        #expect(vscode.requiresAccessibility)
        #expect(vscode.attachmentBudget == 8)

        let rex = DeliveryTarget.application(
            bundleID: "com.superlogical.rex",
            displayName: "Rex",
            pasteMode: .terminalText
        )
        #expect(rex.id == "com.superlogical.rex")
        #expect(!rex.isTivano)
        #expect(rex.displayName == "Rex")
        #expect(rex.bundleID == "com.superlogical.rex")
        #expect(rex.pasteMode == .terminalText)
        #expect(rex.requiresAccessibility)
        #expect(rex.attachmentBudget == 0)
    }

    @Test
    func deliveryTargetCodableRoundTrip() throws {
        let targets: [DeliveryTarget] = [
            .tivano,
            .application(
                bundleID: "com.anthropic.claudefordesktop",
                displayName: "Claude",
                pasteMode: .richDraft
            ),
            .application(
                bundleID: "com.mitchellh.ghostty",
                displayName: "Ghostty",
                pasteMode: .terminalText
            ),
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for target in targets {
            let data = try encoder.encode(target)
            let decoded = try decoder.decode(DeliveryTarget.self, from: data)
            #expect(decoded == target)
        }
    }

    @Test
    func windowContextParserTrimsCollapsesAndDropsDuplicates() {
        let summary = WindowContextParser.normalize(
            appName: "  Cursor  ",
            windowTitle: "  DeliveryTarget.swift\n\n  —   markode  ",
            conversationTitle: "\tAdd   multi-agent\r\ndelivery  ",
            inputHint: "  Ask   Cursor   anything  "
        )
        #expect(
            summary == TargetContextSummary(
                windowTitle: "DeliveryTarget.swift — markode",
                conversationTitle: "Add multi-agent delivery",
                inputHint: "Ask Cursor anything"
            )
        )

        // Blank values and app-name duplicates are dropped.
        let appDuplicates = WindowContextParser.normalize(
            appName: "Claude",
            windowTitle: "  claude  ",
            conversationTitle: "CLAUDE",
            inputHint: "  \n\t  "
        )
        #expect(
            appDuplicates == TargetContextSummary(
                windowTitle: nil,
                conversationTitle: nil,
                inputHint: nil
            )
        )

        // Conversation title equal to or verbatim inside windowTitle is dropped.
        let verbatimSubstring = WindowContextParser.normalize(
            appName: "Claude",
            windowTitle: "Fix login bug — Claude",
            conversationTitle: "fix login bug",
            inputHint: "Ask Claude..."
        )
        #expect(
            verbatimSubstring == TargetContextSummary(
                windowTitle: "Fix login bug — Claude",
                conversationTitle: nil,
                inputHint: "Ask Claude..."
            )
        )

        // Accidental mid-word substring is not treated as verbatim duplication.
        let midWordMatch = WindowContextParser.normalize(
            appName: "Cursor",
            windowTitle: "Authentication.swift — markode",
            conversationTitle: "ent",
            inputHint: nil
        )
        #expect(midWordMatch.conversationTitle == "ent")

        // inputHint equal to appName, windowTitle, or conversationTitle is dropped.
        let hintMatchesWindow = WindowContextParser.normalize(
            appName: "ChatGPT",
            windowTitle: "Release notes",
            conversationTitle: "Draft summary",
            inputHint: "release notes"
        )
        #expect(hintMatchesWindow.inputHint == nil)

        let hintMatchesConversation = WindowContextParser.normalize(
            appName: "ChatGPT",
            windowTitle: "ChatGPT",
            conversationTitle: "Draft summary",
            inputHint: "DRAFT SUMMARY"
        )
        #expect(hintMatchesConversation.windowTitle == nil)
        #expect(hintMatchesConversation.conversationTitle == "Draft summary")
        #expect(hintMatchesConversation.inputHint == nil)

        let hintMatchesApp = WindowContextParser.normalize(
            appName: "Zed",
            windowTitle: "markode",
            conversationTitle: "Agent panel",
            inputHint: "zed"
        )
        #expect(hintMatchesApp.inputHint == nil)
    }

    @Test
    func windowContextParserTruncatesLongInputHintCleanly() throws {
        let exact80 = String(repeating: "a", count: 80)
        let exactSummary = WindowContextParser.normalize(
            appName: "Cursor",
            windowTitle: "markode",
            conversationTitle: nil,
            inputHint: exact80
        )
        #expect(exactSummary.inputHint == exact80)
        #expect(exactSummary.inputHint?.count == 80)

        let longWords = "Please review the sidebar alignment and spacing in the settings panel before shipping this release"
        let wordsSummary = WindowContextParser.normalize(
            appName: "Cursor",
            windowTitle: "markode",
            conversationTitle: nil,
            inputHint: longWords
        )
        let truncatedWords = try #require(wordsSummary.inputHint)
        #expect(truncatedWords.count <= 80)
        #expect(truncatedWords.hasSuffix("…"))
        #expect(!truncatedWords.hasSuffix(" …"))
        #expect(truncatedWords == "Please review the sidebar alignment and spacing in the settings panel before…")

        let longCJK = String(repeating: "测", count: 95)
        let cjkSummary = WindowContextParser.normalize(
            appName: "Claude",
            windowTitle: "修复布局",
            conversationTitle: nil,
            inputHint: longCJK
        )
        let truncatedCJK = try #require(cjkSummary.inputHint)
        #expect(truncatedCJK.count == 80)
        #expect(truncatedCJK.hasSuffix("…"))

        let longDuplicate = String(repeating: "x", count: 95)
        let duplicateSummary = WindowContextParser.normalize(
            appName: "Cursor",
            windowTitle: longDuplicate,
            conversationTitle: nil,
            inputHint: longDuplicate
        )
        #expect(duplicateSummary.windowTitle == longDuplicate)
        #expect(duplicateSummary.inputHint == nil)
    }
}
