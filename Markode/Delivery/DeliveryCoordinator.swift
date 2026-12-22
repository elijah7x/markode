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
    /// The user has to look at the target's draft next, so Markode must not cover it.
    var keepsTargetInFront = false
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
        let connections = await client.discover()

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

    func exportForManualUse(_ ids: [UUID], snapshot: PoolSnapshot) async throws -> ExportedBundle {
        let selected = Set(ids)
        let fragments = snapshot.fragments.filter { selected.contains($0.id) }
        guard !fragments.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        return try await exportManual(fragments, sessions: snapshot.sessions, language: preferences.promptLanguage.resolved)
    }

    private func exportManual(
        _ fragments: [Fragment], sessions: [CaptureSession], language: PromptLanguage
    ) async throws -> ExportedBundle {
        let plan = DeliveryPlan.make(fragments: fragments, sessions: sessions, attachmentBudget: 0)
        return try await BundleExporter.export(plan, store: store, language: language)
    }

    private func copyFallback(_ bundle: ExportedBundle, automatic: Bool) -> DeliveryOutcome {
        let copied = UniversalPaster.copyText(bundle.promptText, automatic: automatic)
        let message: String
        if !copied {
            message = String(localized: "Couldn't copy the draft.")
        } else if automatic {
            message = String(localized: "Couldn't confirm the target window or input. Only text and file paths were copied.")
        } else {
            message = String(localized: "Only text and file paths were copied. Items remain staged.")
        }
        return DeliveryOutcome(notice: Notice(text: message, isError: automatic || !copied), bundle: bundle)
    }

    func deliver(
        _ ids: [UUID],
        snapshot: PoolSnapshot,
        to target: DeliveryTarget,
        copyOnlyFallback: Bool = false,
        confirmedContext: InspectedTargetContext? = nil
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

        case .application(let bundleID, let displayName):
            return await deliverToApplication(
                bundleID: bundleID,
                displayName: displayName,
                attachmentBudget: target.attachmentBudget,
                fragments: fragments,
                sessions: sessions,
                language: language,
                copyOnlyFallback: copyOnlyFallback,
                confirmedContext: confirmedContext
            )
        }
    }

    private func deliverToApplication(
        bundleID: String,
        displayName: String,
        attachmentBudget: Int,
        fragments: [Fragment],
        sessions: [CaptureSession],
        language: PromptLanguage,
        copyOnlyFallback: Bool,
        confirmedContext: InspectedTargetContext?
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
            return copyFallback(bundle, automatic: false)
        }

        do {
            let result = try await UniversalPaster.paste(
                bundle: bundle,
                to: .application(bundleID: bundleID, displayName: displayName),
                confirmed: confirmedContext
            )
            switch result {
            case .unconfirmed:
                return DeliveryOutcome(
                    notice: Notice(
                        text: String(localized: "Paste sent. Check the draft before marking these items as delivered."),
                        isError: true
                    ),
                    bundle: bundle,
                    keepsTargetInFront: true
                )
            case .confirmed:
                try? await store.setStatus(fragmentIDs, to: .delivered)
            }
            let message: String = if !bundle.attachmentURLs.isEmpty {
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
        } catch UniversalPasteError.afterImages {
            return DeliveryOutcome(
                notice: Notice(
                    text: String(localized: "Images may already be in the draft. Remove them before retrying."),
                    isError: true
                ),
                bundle: bundle
            )
        } catch UniversalPasteError.unverifiedTarget {
            let changeCount = NSPasteboard.general.changeCount
            try? FileManager.default.removeItem(at: bundle.directory)
            guard let manual = try? await exportManual(fragments, sessions: sessions, language: language),
                  NSPasteboard.general.changeCount == changeCount else {
                return DeliveryOutcome(
                    notice: Notice(text: String(localized: "Couldn't copy the draft."), isError: true),
                    bundle: nil
                )
            }
            return copyFallback(manual, automatic: true)
        } catch {
            try? FileManager.default.removeItem(at: bundle.directory)
            let clipboardChanged = if case UniversalPasteError.clipboardChanged = error { true } else { false }
            return DeliveryOutcome(
                notice: Notice(
                    text: clipboardChanged
                        ? String(localized: "The clipboard changed before pasting. Nothing was sent. Try again.")
                        : String(localized: "Couldn't paste into \(displayName)."),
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
                activate: true
            )

            do {
                NSApp.yieldActivation(toApplicationWithBundleIdentifier: Self.bundleIdentifier(for: edition))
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
                    let failedBeforeSend = reason.hasPrefix("connect_errno_")
                        || ["endpoint_permission", "peer_mismatch", "path_too_long"].contains(reason)
                    return DeliveryOutcome(
                        notice: Notice(
                            text: failedBeforeSend
                                ? String(localized: "Couldn't reach Tivano (\(reason)).")
                                : Self.unknownResult,
                            isError: true
                        ),
                        bundle: bundle
                    )
                }
            } catch {
                return DeliveryOutcome(
                    notice: Notice(
                        text: Self.unknownResult,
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
        case .application(let bundleID, _):
            return [bundleID]
        }
    }

    private static var unknownResult: String {
        String(localized: "The delivery result is unknown. Check the Tivano draft before retrying.")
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
