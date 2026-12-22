import AppKit
import AppUpdateKit
import Foundation
import MarkodeCore
import Observation

nonisolated struct Notice: Equatable, Sendable {
    var text: String
    var isError: Bool
}

nonisolated struct PendingDelivery: Equatable, Sendable {
    var fragmentIDs: [UUID]
    var target: DeliveryTarget
    var itemCount: Int
    var estimatedImageCount: Int
    var context: InspectedTargetContext?
    var isInspecting: Bool
}

nonisolated enum SettingsSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case capture
    case permissions
    case delivery
    case storage
    case about
    case hushwood

    var id: String { rawValue }
}

@Observable
final class AppModel {
    let store: FragmentStore
    let preferences: Preferences
    let delivery: DeliveryCoordinator

    private let hotkeyCenter = HotkeyCenter()
    private var statusItem: StatusItemController?
    private var floatingButton: FloatingButtonController?
    private var tray: TrayController?
    private var overlay: OverlayController?
    @ObservationIgnored private var retentionLoop: Task<Void, Never>?
    /// Background OCR per newly saved mark; `send` waits for the selected ones.
    @ObservationIgnored private var pendingOCR: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var inspectTask: Task<Void, Never>?

    @ObservationIgnored private var targetRefresh: Task<Void, Never>?
    @ObservationIgnored private var pendingWrites = 0

    var hasUnsavedDraft: Bool { overlay?.hasUnsavedDraft == true }

    func showUnsavedDraftWarning() {
        overlay?.showUnsavedDraftWarning()
    }

    func flushPendingWork() async {
        // Ending field editing schedules note saves on the next main actor turn.
        await Task.yield()
        repeat {
            try? await Task.sleep(for: .milliseconds(20))
        } while !Task.isCancelled && (pendingWrites > 0 || !pendingOCR.isEmpty || isSending)
    }

    var permissions: PermissionCompanionController {
        PermissionCompanionController.shared
    }

    var snapshot: PoolSnapshot = .empty {
        didSet {
            rebuildDerivedIndexes()
        }
    }
    private(set) var sessionsByID: [UUID: CaptureSession] = [:]
    private(set) var stagedFragments: [Fragment] = []
    private(set) var deliveredFragments: [Fragment] = []
    var tivano: TivanoAvailability = .unknown
    private(set) var isTivanoInstalled = false
    var discoveredTargets: [DiscoveredTarget] = []
    var pendingDelivery: PendingDelivery? = nil
    var notice: Notice?
    var lastBundle: ExportedBundle?
    var isMarking: Bool = false
    var hotkeyRegistrationFailed: Bool = false
    var isSending: Bool = false
    var isShowingSettings: Bool = false
    var isShowingHushwood: Bool = false
    var settingsScrollTarget: SettingsSection? = nil

    var stagedCount: Int {
        stagedFragments.count
    }

    var deliveredCount: Int {
        deliveredFragments.count
    }

    func session(for id: UUID) -> CaptureSession? {
        sessionsByID[id]
    }

    var isUpdateReadyToInstall: Bool {
        if case .ready = MarkodeUpdates.updater.phase {
            return true
        }
        return false
    }

    var hasAvailableUpdate: Bool {
        if isUpdateReadyToInstall {
            return true
        }
        if case .available = MarkodeUpdates.checker.state {
            return true
        }
        return false
    }

    init(store: FragmentStore, preferences: Preferences) {
        self.store = store
        self.preferences = preferences
        self.delivery = DeliveryCoordinator(store: store, preferences: preferences)
        rebuildDerivedIndexes()
    }

    private func rebuildDerivedIndexes() {
        sessionsByID = Dictionary(
            snapshot.sessions.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )

        var staged: [Fragment] = []
        var delivered: [Fragment] = []
        staged.reserveCapacity(snapshot.fragments.count)
        for fragment in snapshot.fragments {
            switch fragment.status {
            case .staged:
                staged.append(fragment)
            case .delivered:
                delivered.append(fragment)
            }
        }
        staged.reverse()
        delivered.sort { lhs, rhs in
            let lhsDate = lhs.deliveredAt ?? lhs.createdAt
            let rhsDate = rhs.deliveredAt ?? rhs.createdAt
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.number > rhs.number
        }

        stagedFragments = staged
        deliveredFragments = delivered
    }

    func start() {
        statusItem = StatusItemController(model: self)
        floatingButton = FloatingButtonController(model: self)
        tray = TrayController(model: self)
        overlay = OverlayController(model: self)
        applyEntryPreferences()
        Task {
            await reload()
            await applyRetention()
            if store.didRecoverFromCorruption {
                notice = Notice(
                    text: String(localized: "The library was damaged. Your old images were kept in the data folder."),
                    isError: true
                )
            }
        }
        // A menu-bar app can run for weeks without a delivery, so retention also runs hourly.
        retentionLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3_600))
                await self?.applyRetention()
            }
        }
        MarkodeUpdates.configure(
            automaticCheckEnabled: { [weak self] in
                self?.preferences.autoUpdateEnabled ?? true
            },
            automaticInstallEnabled: { [weak self] in
                self?.preferences.autoUpdateEnabled ?? false
            },
            canInstallSilently: { [weak self] in
                guard let self else { return false }
                return !self.isMarking
                    && !self.isSending
                    && self.pendingDelivery == nil
                    && !self.isShowingSettings
                    && NSApp.modalWindow == nil
                    && !(NSApp.isActive && NSApp.keyWindow != nil)
            }
        )
        MarkodeUpdates.checker.start(
            automatic: { [weak self] in self?.preferences.autoUpdateEnabled ?? true },
            channel: preferences.updateChannel
        )
    }

    func applyEntryPreferences() {
        hotkeyCenter.unregister()
        if preferences.hotkeyEnabled {
            let registered = hotkeyCenter.register(preferences.hotkey) { [weak self] in
                self?.startMarking()
            }
            hotkeyRegistrationFailed = !registered
        } else {
            hotkeyRegistrationFailed = false
        }

        if preferences.floatingButtonEnabled && !isMarking {
            floatingButton?.show()
        } else {
            floatingButton?.hide()
        }
    }

    func reload() async {
        snapshot = await store.snapshot()
    }

    func startMarking() {
        guard !isMarking else { return }

        guard ScreenRecordingPermission.isGranted else {
            _ = ScreenRecordingPermission.request()
            notice = Notice(
                text: String(localized: "Grant Screen Recording access in System Settings to mark the screen."),
                isError: true
            )
            openSettings(section: .permissions)
            return
        }

        isMarking = true
        floatingButton?.hide()
        Task {
            do {
                let frame = try await ScreenCapturer.freezeDisplayUnderMouse()
                overlay?.present(frame)
                TextRecognizer.warmUp()
            } catch {
                isMarking = false
                if preferences.floatingButtonEnabled {
                    floatingButton?.show()
                }
                notice = Notice(text: error.localizedDescription, isError: true)
            }
        }
    }

    func commitFragment(
        in frame: FrozenFrame,
        rect: PixelRect,
        note: String,
        annotations: [FragmentAnnotation] = []
    ) async throws -> Fragment {
        pendingWrites += 1
        defer { pendingWrites -= 1 }
        let window = frame.session.window(containing: rect)
        let container = window?.frame ?? PixelRect(size: frame.session.frameSize)
        let region = RegionHint.locate(rect, in: container)
        let basePadding = Int((12.0 * frame.session.scale).rounded())
        let padding = annotations.isEmpty ? basePadding : max(basePadding, 16)

        let image = frame.image
        let cropTask = Task.detached(priority: .userInitiated) { () throws -> Data in
            try Self.encodeCrop(
                image: image,
                rect: rect,
                annotations: annotations,
                padding: padding
            )
        }

        let cropPNG = try await cropTask.value
        let framePNG = try await frame.framePNG()
        // One store call: retention running meanwhile must not see the new session empty.
        let fragment = try await store.addFragment(
            in: frame.session,
            framePNG: framePNG,
            rect: rect,
            note: note,
            window: window,
            region: region,
            nearbyText: [],
            cropPNG: cropPNG,
            annotations: annotations
        )
        await reload()

        let store = self.store
        let fragmentID = fragment.id
        pendingOCR[fragmentID] = Task.detached(priority: .utility) { [weak self] in
            let lines = await TextRecognizer.nearbyText(in: image, around: rect)
            if !lines.isEmpty {
                try? await store.updateNearbyText(fragmentID, lines: lines)
            }
            await self?.ocrFinished(fragmentID, changed: !lines.isEmpty)
        }

        return fragment
    }

    private func ocrFinished(_ id: UUID, changed: Bool) async {
        pendingOCR[id] = nil
        if changed {
            await reload()
        }
    }

    func markingEnded() {
        isMarking = false
        if preferences.floatingButtonEnabled {
            floatingButton?.show()
        }
        Task {
            await reload()
            await applyRetention()
        }
    }

    func updateNote(_ id: UUID, note: String) async {
        pendingWrites += 1
        defer { pendingWrites -= 1 }
        do {
            try await store.updateNote(id, note: note)
            await reload()
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    func deleteThrowing(_ ids: [UUID]) async throws {
        guard !ids.isEmpty else { return }
        try await store.delete(ids)
        for id in ids {
            pendingOCR.removeValue(forKey: id)?.cancel()
        }
        await ThumbnailLoader.shared.evict(ids)
        await reload()
    }

    func delete(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        do {
            try await deleteThrowing(ids)
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    func setStatus(_ ids: [UUID], to status: FragmentStatus) async {
        guard !ids.isEmpty else { return }
        do {
            try await store.setStatus(ids, to: status)
            await reload()
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    func deleteDelivered() async {
        let ids = deliveredFragments.map(\.id)
        await delete(ids)
    }

    func applyRetention() async {
        // Defer pruning while marking or delivering; both apply retention when they end.
        guard !isSending, !isMarking, let interval = preferences.retention.interval else { return }
        do {
            let summary = try await store.prune(before: Date().addingTimeInterval(-interval))
            if summary.fragments > 0 {
                await ThumbnailLoader.shared.removeAll()
                await reload()
                let activeIDs = Set(snapshot.fragments.map(\.id))
                for id in Array(pendingOCR.keys) where !activeIDs.contains(id) {
                    pendingOCR.removeValue(forKey: id)?.cancel()
                }
            }
            if let lastBundle, !FileManager.default.fileExists(atPath: lastBundle.directory.path) {
                self.lastBundle = nil
            }
        } catch {
            notice = Notice(
                text: String(localized: "Couldn't clean up old items."),
                isError: true
            )
        }
    }

    func deleteAllBundles() async {
        do {
            _ = try await store.deleteAllBundles()
            lastBundle = nil
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    func dismissNotice() {
        notice = nil
    }

    private var activeTivanoEdition: TivanoEdition? {
        switch tivano {
        case .ready(let edition), .unsupported(let edition):
            edition
        case .unknown, .notRunning:
            nil
        }
    }

    func refreshTivano() async {
        tivano = await delivery.availability()
    }

    func refreshTargets() async {
        if let targetRefresh {
            await targetRefresh.value
            return
        }
        let task = Task {
            defer { targetRefresh = nil }
            await refreshTivano()
            isTivanoInstalled = DeliveryCoordinator.bundleIdentifiers(for: .tivano).contains {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
            }
            discoveredTargets = TargetInspector.discoverRunningTargets(tivanoStatus: tivano)
            if !preferences.hasChosenDeliveryTarget {
                let useAgent = !isTivanoInstalled && !discoveredTargets.contains { $0.target.isTivano && $0.isRunning }
                let agent = discoveredTargets.first { $0.isKnownAgent && !$0.target.isTivano && $0.isRunning }
                preferences.automaticDeliveryTarget = useAgent ? (agent?.target ?? .tivano) : .tivano
            }
        }
        targetRefresh = task
        await task.value
    }

    func selectDeliveryTarget(_ target: DeliveryTarget) {
        preferences.selectedDeliveryTarget = target
    }

    func beginDeliveryConfirmation(for ids: [UUID]) {
        guard !ids.isEmpty, !isSending else { return }
        let idSet = Set(ids)
        let selected = snapshot.fragments.filter { idSet.contains($0.id) }
        guard !selected.isEmpty else { return }

        let target = preferences.selectedDeliveryTarget
        let plan = DeliveryPlan.make(
            fragments: selected,
            sessions: snapshot.sessions,
            attachmentBudget: target.attachmentBudget
        )
        pendingDelivery = PendingDelivery(
            fragmentIDs: selected.map(\.id),
            target: target,
            itemCount: selected.count,
            estimatedImageCount: plan.attachedImages.count,
            context: nil,
            isInspecting: true
        )
        refreshPendingDeliveryContext()
    }

    func changePendingTarget(_ target: DeliveryTarget) {
        guard let pending = pendingDelivery, !isSending else { return }
        selectDeliveryTarget(target)
        beginDeliveryConfirmation(for: pending.fragmentIDs)
    }

    func copyPendingDraft() async {
        guard let pending = pendingDelivery, !isSending else { return }
        cancelPendingDelivery()
        await copyDraft(pending.fragmentIDs)
    }

    func copyDraft(_ ids: [UUID]) async {
        await manualExport(ids, reveal: false)
    }

    func revealImages(_ ids: [UUID]) async {
        await manualExport(ids, reveal: true)
    }

    private func manualExport(_ ids: [UUID], reveal: Bool) async {
        guard !ids.isEmpty, !isSending else { return }
        isSending = true
        defer {
            isSending = false
            // A preparation that finished during this export skipped its own cleanup.
            if pendingDelivery == nil { AccessibilityTree.releaseAll() }
        }
        for id in ids { await pendingOCR[id]?.value }
        await reload()
        do {
            let bundle = try await delivery.exportForManualUse(ids, snapshot: snapshot)
            lastBundle = bundle
            if reveal {
                NSWorkspace.shared.activateFileViewerSelecting(bundle.imageURLs)
            } else {
                let copied = UniversalPaster.copyText(bundle.promptText)
                notice = Notice(
                    text: copied
                        ? String(localized: "Only text and file paths were copied. Items remain staged.")
                        : String(localized: "Couldn't copy the draft."),
                    isError: !copied
                )
                if !copied { openTray() }
            }
        } catch {
            notice = Notice(text: String(localized: "Couldn't prepare the images."), isError: true)
            openTray()
        }
    }

    func refreshPendingDeliveryContext() {
        inspectTask?.cancel()
        guard var current = pendingDelivery else { return }
        let target = current.target
        current.isInspecting = true
        pendingDelivery = current

        inspectTask = Task { [weak self] in
            guard let self else { return }
            if target.isTivano {
                await self.refreshTivano()
            }
            await TargetInspector.prepare(target)
            // The sheet may have closed meanwhile, after its own cleanup already ran.
            if self.pendingDelivery == nil && !self.isSending { AccessibilityTree.releaseAll() }
            guard !Task.isCancelled else { return }
            let context = await TargetInspector.inspect(
                target: target,
                tivanoEdition: self.activeTivanoEdition
            )
            guard !Task.isCancelled else { return }
            if var active = self.pendingDelivery, active.target == target {
                active.context = context
                active.isInspecting = false
                self.pendingDelivery = active
            }
        }
    }

    func cancelPendingDelivery() {
        inspectTask?.cancel()
        inspectTask = nil
        pendingDelivery = nil
        AccessibilityTree.releaseAll()
    }

    func confirmPendingDelivery(copyOnlyFallback: Bool = false) async {
        guard let pending = pendingDelivery, !pending.isInspecting, let confirmedContext = pending.context else {
            return
        }
        inspectTask?.cancel()
        inspectTask = nil
        pendingDelivery = nil
        await send(
            pending.fragmentIDs,
            via: pending.target,
            copyOnlyFallback: copyOnlyFallback,
            confirmedContext: confirmedContext,
            pendingTemplate: pending
        )
    }

    func send(
        _ ids: [UUID],
        via target: DeliveryTarget,
        copyOnlyFallback: Bool = false,
        confirmedContext: InspectedTargetContext? = nil,
        pendingTemplate: PendingDelivery? = nil
    ) async {
        guard !isSending else { return }
        isSending = true

        // A bundle exported before a mark's OCR lands would lack its recognized text for good.
        for id in ids {
            await pendingOCR[id]?.value
        }
        await reload()

        if !copyOnlyFallback, let confirmedContext {
            if target.isTivano {
                await refreshTivano()
            }
            let latestContext = await TargetInspector.inspect(
                target: target,
                tivanoEdition: activeTivanoEdition
            )
            if !latestContext.showsSameTarget(as: confirmedContext) {
                isSending = false
                if var updatedPending = pendingTemplate {
                    updatedPending.context = latestContext
                    updatedPending.isInspecting = false
                    pendingDelivery = updatedPending
                }
                notice = Notice(
                    text: String(localized: "Active window in \(target.displayName) changed. Please review and confirm again."),
                    isError: true
                )
                openTray()
                return
            }
        }

        let outcome = await delivery.deliver(
            ids,
            snapshot: snapshot,
            to: target,
            copyOnlyFallback: copyOnlyFallback,
            confirmedContext: confirmedContext
        )
        notice = outcome.notice
        if outcome.notice.isError && !outcome.keepsTargetInFront { openTray() }
        if let bundle = outcome.bundle {
            lastBundle = bundle
        }
        AccessibilityTree.releaseAll()
        await reload()
        await refreshTargets()
        isSending = false
        // Retention waits while a delivery reads its items' frames and crops; catch up now.
        await applyRetention()
    }

    func activateTargetApp(_ target: DeliveryTarget) {
        let bundleIDs = DeliveryCoordinator.bundleIdentifiers(
            for: target,
            preferredTivano: activeTivanoEdition
        )
        for bundleID in bundleIDs {
            if UniversalPaster.activateApp(bundleID: bundleID) {
                return
            }
        }
    }

    func copyFragmentText(_ fragment: Fragment) async {
        if let ocrTask = pendingOCR[fragment.id] {
            await ocrTask.value
            await reload()
        }
        let latest = snapshot.fragments.first(where: { $0.id == fragment.id }) ?? fragment
        let text = PromptComposer.composeSingleItem(
            fragment: latest,
            session: session(for: latest.sessionID),
            language: preferences.promptLanguage.resolved
        )
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        notice = Notice(
            text: String(localized: "Copied text for #\(latest.number)."),
            isError: false
        )
    }

    func openTray() {
        tray?.show()
    }

    func openSettings(section: SettingsSection? = nil) {
        if section == .hushwood {
            isShowingHushwood = true
            settingsScrollTarget = nil
        } else {
            isShowingHushwood = false
            settingsScrollTarget = section
        }
        isShowingSettings = true
        tray?.show()
    }

    func closeSettings() {
        isShowingSettings = false
        isShowingHushwood = false
        settingsScrollTarget = nil
    }

    func toggleSettings() {
        if tray?.isWindowVisible == true && isShowingSettings {
            closeSettings()
        } else {
            openSettings()
        }
    }

    func checkForUpdates() {
        openSettings(section: .about)
        Task {
            await MarkodeUpdates.checker.checkNow()
        }
    }

    func applyUpdateChannelChange() {
        MarkodeUpdates.checker.channelChanged(to: preferences.updateChannel)
    }

    func applyAutoUpdatePreference() {
        MarkodeUpdates.updater.automaticUpdatePreferenceChanged(enabled: preferences.autoUpdateEnabled)
        guard preferences.autoUpdateEnabled,
              case .available(let update) = MarkodeUpdates.checker.state,
              case .idle = MarkodeUpdates.updater.phase else {
            return
        }
        MarkodeUpdates.updater.prepare(update)
    }

    func prepareAvailableUpdate() {
        guard case .available(let update) = MarkodeUpdates.checker.state else { return }
        MarkodeUpdates.updater.prepare(update)
    }

    func installUpdateNow() {
        MarkodeUpdates.updater.installNowAndRelaunch()
    }

    private nonisolated static func encodeCrop(
        image: SendableImage,
        rect: PixelRect,
        annotations: [FragmentAnnotation],
        padding: Int
    ) throws -> Data {
        let cropped: CGImage? = if annotations.isEmpty {
            ImageRendering.crop(image.cgImage, to: rect, padding: padding)
        } else {
            ImageRendering.annotatedCrop(
                image.cgImage,
                markRect: rect,
                annotations: annotations,
                padding: padding
            )
        }
        guard let cropped,
              let data = ImageRendering.pngData(cropped) else {
            throw CaptureError.captureFailed(String(localized: "Couldn't crop the marked area."))
        }
        return data
    }
}
