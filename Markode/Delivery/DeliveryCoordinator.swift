import AppKit
import Foundation
import MarkodeCore

nonisolated enum TivanoAvailability: Equatable, Sendable {
    case unknown
    case notRunning
    case unsupported(TivanoEdition)
    case ready(TivanoEdition)
}

nonisolated struct DeliveryOutcome: Sendable {
    var notice: Notice
    var bundle: ExportedBundle?
}

final class DeliveryCoordinator {
    private let store: FragmentStore
    private let preferences: Preferences
    private let client: TivanoClient

    init(
        store: FragmentStore,
        preferences: Preferences,
        client: TivanoClient = TivanoClient()
    ) {
        self.store = store
        self.preferences = preferences
        self.client = client
    }

    func resolve() async -> (TivanoConnection?, TivanoAvailability) {
        let endpoints = preferences.tivanoTarget.editions.map { TivanoEndpoint.standard($0) }
        let connections = await client.discover(endpoints)

        if let supported = connections.first(where: { $0.welcome.supportsDraftAppend }) {
            return (supported, .ready(supported.welcome.edition))
        }
        if let running = connections.first {
            return (running, .unsupported(running.welcome.edition))
        }
        return (nil, .notRunning)
    }

    func availability() async -> TivanoAvailability {
        let (_, status) = await resolve()
        return status
    }

    func deliver(
        _ ids: [UUID],
        snapshot: PoolSnapshot,
        to target: DeliveryTarget,
        copyOnlyFallback: Bool = false
    ) async -> DeliveryOutcome {
        let idSet = Set(ids)
        let fragments = snapshot.fragments.filter { idSet.contains($0.id) }
        let sessions = snapshot.sessions

        guard !fragments.isEmpty else {
            return DeliveryOutcome(
                notice: Notice(
                    text: String(localized: "Select at least one item."),
                    isError: true
                ),
                bundle: nil
            )
        }

        let language = preferences.promptLanguage.resolved

        switch target {
        case .tivano:
            let (connection, status) = await resolve()
            switch status {
            case .ready(let edition):
                guard let connection else {
                    return DeliveryOutcome(
                        notice: Notice(text: Self.notRunningNotice, isError: true),
                        bundle: nil
                    )
                }
                return await deliverToTivano(
                    connection: connection,
                    edition: edition,
                    fragments: fragments,
                    sessions: sessions,
                    language: language
                )

            case .notRunning, .unknown:
                return DeliveryOutcome(
                    notice: Notice(text: Self.notRunningNotice, isError: true),
                    bundle: nil
                )

            case .unsupported(let edition):
                return DeliveryOutcome(
                    notice: Notice(text: Self.unsupportedNotice(for: edition), isError: true),
                    bundle: nil
                )
            }

        case .application(let bundleID, let displayName, let pasteMode):
            return await deliverToApplication(
                bundleID: bundleID,
                displayName: displayName,
                pasteMode: pasteMode,
                attachmentBudget: target.attachmentBudget,
                fragments: fragments,
                sessions: sessions,
                language: language,
                copyOnlyFallback: copyOnlyFallback
            )
        }
    }

    private func deliverToApplication(
        bundleID: String,
        displayName: String,
        pasteMode: AgentPasteMode,
        attachmentBudget: Int,
        fragments: [Fragment],
        sessions: [CaptureSession],
        language: PromptLanguage,
        copyOnlyFallback: Bool
    ) async -> DeliveryOutcome {
        let fragmentIDs = fragments.map(\.id)
        let count = fragments.count
        let budget = copyOnlyFallback ? 0 : attachmentBudget

        let plan = DeliveryPlan.make(
            fragments: fragments,
            sessions: sessions,
            attachmentBudget: budget
        )
        let bundle: ExportedBundle
        do {
            bundle = try await BundleExporter.export(plan, store: store, language: language)
        } catch {
            return DeliveryOutcome(
                notice: Notice(
                    text: String(localized: "Couldn't prepare the images."),
                    isError: true
                ),
                bundle: nil
            )
        }

        if copyOnlyFallback {
            let activated = UniversalPaster.copyDraftAndActivate(bundle: bundle, bundleID: bundleID)
            if activated {
                return DeliveryOutcome(
                    notice: Notice(
                        text: String(localized: "Copied draft and opened \(displayName). Press ⌘V to paste."),
                        isError: false
                    ),
                    bundle: bundle
                )
            }
            return DeliveryOutcome(
                notice: Notice(
                    text: String(localized: "Copied draft, but couldn't switch to \(displayName). Open it and press ⌘V."),
                    isError: true
                ),
                bundle: bundle
            )
        }

        do {
            try await UniversalPaster.paste(
                bundle: bundle,
                to: bundleID,
                appName: displayName,
                mode: pasteMode
            )
            try? await store.setStatus(fragmentIDs, to: .delivered)
            let message: String = if pasteMode == .richDraft && !bundle.attachmentURLs.isEmpty {
                String(
                    localized: "Pasted \(count) items and \(bundle.attachmentURLs.count) images into \(displayName)."
                )
            } else {
                String(localized: "Pasted \(count) items into \(displayName).")
            }
            return DeliveryOutcome(
                notice: Notice(text: message, isError: false),
                bundle: bundle
            )
        } catch let error as UniversalPasteError {
            try? FileManager.default.removeItem(at: bundle.directory)
            if case .noEditableInput(let name) = error {
                let fallbackPlan = DeliveryPlan.make(
                    fragments: fragments,
                    sessions: sessions,
                    attachmentBudget: 0
                )
                if let fallbackBundle = try? await BundleExporter.export(
                    fallbackPlan,
                    store: store,
                    language: language
                ) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(fallbackBundle.promptText, forType: .string)
                    return DeliveryOutcome(
                        notice: Notice(
                            text: String(localized: "Couldn't confirm an active chat input in \(name). Draft copied — click the chat box and press ⌘V."),
                            isError: true
                        ),
                        bundle: fallbackBundle
                    )
                }
            }
            return DeliveryOutcome(
                notice: Notice(
                    text: Self.universalPasteErrorMessage(for: error, appName: displayName),
                    isError: true
                ),
                bundle: nil
            )
        } catch {
            try? FileManager.default.removeItem(at: bundle.directory)
            return DeliveryOutcome(
                notice: Notice(
                    text: String(localized: "Couldn't paste into \(displayName) (\(error.localizedDescription))."),
                    isError: true
                ),
                bundle: nil
            )
        }
    }

    /// Exports the bundle and appends it to the Tivano draft. Tivano takes the images all or
    /// nothing: when the draft lacks free slots it answers `bounds` with `attachment_room=<n>`,
    /// and the delivery is planned again once with that budget (the rest go by path).
    private func deliverToTivano(
        connection: TivanoConnection,
        edition: TivanoEdition,
        fragments: [Fragment],
        sessions: [CaptureSession],
        language: PromptLanguage
    ) async -> DeliveryOutcome {
        let fragmentIDs = fragments.map(\.id)
        let count = fragments.count
        var budget = connection.welcome.maxDraftAttachments ?? 8
        var replanned = false

        while true {
            let plan = DeliveryPlan.make(
                fragments: fragments,
                sessions: sessions,
                attachmentBudget: budget
            )
            let bundle: ExportedBundle
            do {
                bundle = try await BundleExporter.export(plan, store: store, language: language)
            } catch {
                return DeliveryOutcome(
                    notice: Notice(
                        text: String(localized: "Couldn't prepare the images."),
                        isError: true
                    ),
                    bundle: nil
                )
            }

            let draft = TivanoDraft(
                text: bundle.promptText,
                attachmentPaths: bundle.attachmentURLs.map(\.path),
                activate: preferences.activateTivanoAfterSend
            )

            do {
                if preferences.activateTivanoAfterSend {
                    // macOS lets Tivano come to the front only when the active app yields activation to it.
                    NSApp.yieldActivation(
                        toApplicationWithBundleIdentifier: Self.bundleIdentifier(for: edition)
                    )
                }
                _ = try await client.appendDraft(draft, to: connection.endpoint)
                try? await store.setStatus(fragmentIDs, to: .delivered)
                return DeliveryOutcome(
                    notice: Notice(
                        text: String(localized: "Added \(count) items to the \(edition.displayName) draft."),
                        isError: false
                    ),
                    bundle: bundle
                )
            } catch let error as TivanoClientError {
                if !replanned, case .rejected(let failure) = error,
                   let room = failure.attachmentRoom, room < budget {
                    try? FileManager.default.removeItem(at: bundle.directory)
                    budget = room
                    replanned = true
                    continue
                }
                switch error {
                case .notRunning:
                    try? FileManager.default.removeItem(at: bundle.directory)
                    return DeliveryOutcome(
                        notice: Notice(text: Self.notRunningNotice, isError: true),
                        bundle: nil
                    )
                case .unsupported(let unsupportedEdition):
                    try? FileManager.default.removeItem(at: bundle.directory)
                    return DeliveryOutcome(
                        notice: Notice(text: Self.unsupportedNotice(for: unsupportedEdition), isError: true),
                        bundle: nil
                    )
                case .rejected(let failure):
                    return DeliveryOutcome(
                        notice: Notice(text: Self.rejectedMessage(for: failure), isError: true),
                        bundle: bundle
                    )
                case .transport(let reason):
                    return DeliveryOutcome(
                        notice: Notice(
                            text: String(localized: "Couldn't reach Tivano (\(reason))."),
                            isError: true
                        ),
                        bundle: bundle
                    )
                }
            } catch {
                return DeliveryOutcome(
                    notice: Notice(
                        text: String(localized: "Couldn't reach Tivano (\(error.localizedDescription))."),
                        isError: true
                    ),
                    bundle: bundle
                )
            }
        }
    }

    private static var notRunningNotice: String {
        String(localized: "Tivano isn't running. Open Tivano to send this draft.")
    }

    private static func unsupportedNotice(for edition: TivanoEdition) -> String {
        String(localized: "\(edition.displayName) doesn't support drafts yet. Update Tivano to send.")
    }

    nonisolated static func bundleIdentifier(for edition: TivanoEdition) -> String {
        switch edition {
        case .release:
            "dev.tivano.Tivano"
        case .preview:
            "dev.tivano.Tivano.preview"
        case .dev:
            "dev.tivano.Tivano.dev"
        }
    }

    nonisolated static func bundleIdentifiers(
        for target: DeliveryTarget,
        preferredTivano: TivanoEdition? = nil
    ) -> [String] {
        switch target {
        case .tivano:
            var editions: [TivanoEdition] = []
            if let preferredTivano {
                editions.append(preferredTivano)
            }
            for edition in TivanoEdition.allCases where !editions.contains(edition) {
                editions.append(edition)
            }
            return editions.map(bundleIdentifier(for:))
        case .application(let bundleID, _, _):
            return [bundleID]
        }
    }

    private static func universalPasteErrorMessage(
        for error: UniversalPasteError,
        appName: String
    ) -> String {
        switch error {
        case .accessibilityDenied:
            String(localized: "Grant Accessibility access in System Settings to paste into \(appName).")
        case .notRunning(let name):
            String(localized: "\(name) isn't running. Open it and try again.")
        case .noVisibleWindow(let name):
            String(localized: "No visible window found in \(name). Open a chat window and try again.")
        case .noEditableInput(let name):
            String(localized: "Couldn't confirm an active chat input in \(name). Draft copied — click the chat box and press ⌘V.")
        case .focusChanged(let name):
            String(localized: "Stopped pasting because \(name) lost focus.")
        case .activationTimedOut(let name):
            String(localized: "Couldn't bring \(name) to the front. Switch to it and try again.")
        case .eventFailed:
            String(localized: "Couldn't send the paste shortcut to \(appName).")
        }
    }

    private static func rejectedMessage(for failure: TivanoFailure) -> String {
        switch failure.code {
        case "notFound":
            String(localized: "Open the chat you want in Tivano first.")
        case "archived":
            String(localized: "This chat is archived. Open an active chat in Tivano.")
        case "unsupported":
            String(localized: "Tivano can't add a draft to this chat. Open a regular chat.")
        case "disabled":
            String(localized: "Turn on Local control in Tivano Settings → Connections.")
        case "bounds":
            String(localized: "That is too much for one message. Send fewer items.")
        case "invalidRequest":
            String(localized: "Tivano couldn't read the images.")
        case "busy":
            if failure.detail == "editing_message" {
                String(localized: "Finish editing the sent message in Tivano first.")
            } else {
                String(localized: "Tivano is busy. Try again in a moment.")
            }
        case "missingProject":
            String(localized: "This chat's project is missing in Tivano. Open another chat.")
        case "unconfirmed":
            String(localized: "Tivano didn't confirm the draft. Check the chat before sending again.")
        default:
            String(localized: "Tivano refused the draft (\(failure.code)).")
        }
    }
}
