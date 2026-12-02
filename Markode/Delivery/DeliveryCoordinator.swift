import AppKit
import Foundation
import MarkodeCore

nonisolated enum DeliveryTarget: Sendable {
    case tivano
    case clipboard
}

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
        to target: DeliveryTarget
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
        let fragmentIDs = fragments.map(\.id)
        let count = fragments.count

        switch target {
        case .clipboard:
            return await exportAndCopyToClipboard(
                fragments: fragments,
                fragmentIDs: fragmentIDs,
                sessions: sessions,
                language: language,
                successNotice: String(localized: "Copied \(count) items. Paste them into your agent's chat.")
            )

        case .tivano:
            let (connection, status) = await resolve()
            switch status {
            case .ready(let edition):
                guard let connection else {
                    return await exportAndCopyToClipboard(
                        fragments: fragments,
                        fragmentIDs: fragmentIDs,
                        sessions: sessions,
                        language: language,
                        successNotice: Self.notRunningNotice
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
                return await exportAndCopyToClipboard(
                    fragments: fragments,
                    fragmentIDs: fragmentIDs,
                    sessions: sessions,
                    language: language,
                    successNotice: Self.notRunningNotice
                )

            case .unsupported:
                return await exportAndCopyToClipboard(
                    fragments: fragments,
                    fragmentIDs: fragmentIDs,
                    sessions: sessions,
                    language: language,
                    successNotice: Self.unsupportedNotice
                )
            }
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
                    return await exportAndCopyToClipboard(
                        fragments: fragments,
                        fragmentIDs: fragmentIDs,
                        sessions: sessions,
                        language: language,
                        successNotice: Self.notRunningNotice
                    )
                case .unsupported:
                    try? FileManager.default.removeItem(at: bundle.directory)
                    return await exportAndCopyToClipboard(
                        fragments: fragments,
                        fragmentIDs: fragmentIDs,
                        sessions: sessions,
                        language: language,
                        successNotice: Self.unsupportedNotice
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
        String(localized: "Tivano isn't running. Copied to the clipboard — paste it into the chat.")
    }

    private static var unsupportedNotice: String {
        String(localized: "This Tivano can't receive drafts yet. Copied to the clipboard — paste it into the chat.")
    }

    private func exportAndCopyToClipboard(
        fragments: [Fragment],
        fragmentIDs: [UUID],
        sessions: [CaptureSession],
        language: PromptLanguage,
        successNotice: String
    ) async -> DeliveryOutcome {
        let plan = DeliveryPlan.make(
            fragments: fragments,
            sessions: sessions,
            attachmentBudget: 0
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

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(bundle.promptText, forType: .string)

        try? await store.setStatus(fragmentIDs, to: .delivered)
        return DeliveryOutcome(
            notice: Notice(text: successNotice, isError: false),
            bundle: bundle
        )
    }

    private static func bundleIdentifier(for edition: TivanoEdition) -> String {
        switch edition {
        case .release:
            "dev.tivano.Tivano"
        case .preview:
            "dev.tivano.Tivano.preview"
        case .dev:
            "dev.tivano.Tivano.dev"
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
