import AppKit
import AppUpdateKit
import Foundation
import MarkodeCore
import Observation

nonisolated struct Notice: Equatable, Sendable {
    var text: String
    var isError: Bool
}

nonisolated enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case entry
    case permissions
    case delivery
    case storage
    case about
    case hushwood

    var id: String { rawValue }

    static var menuTabs: [SettingsTab] {
        allCases.filter { $0 != .hushwood }
    }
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

    var snapshot: PoolSnapshot = .empty {
        didSet {
            rebuildDerivedIndexes()
        }
    }
    private(set) var sessionsByID: [UUID: CaptureSession] = [:]
    private(set) var stagedFragments: [Fragment] = []
    private(set) var deliveredFragments: [Fragment] = []
    var tivano: TivanoAvailability = .unknown
    var notice: Notice?
    var lastBundle: ExportedBundle?
    var isMarking: Bool = false
    var hotkeyRegistrationFailed: Bool = false
    var isSending: Bool = false
    var isShowingSettings: Bool = false
    var selectedSettingsTab: SettingsTab = .entry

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
        TextRecognizer.warmUp()
        Task {
            await reload()
            await applyRetention()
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
            openSettings(tab: .permissions)
            return
        }

        isMarking = true
        floatingButton?.hide()
        Task {
            do {
                let frame = try await ScreenCapturer.freezeDisplayUnderMouse()
                overlay?.present(frame)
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

    func refreshTivano() async {
        tivano = await delivery.availability()
    }

    func send(_ ids: [UUID], via target: DeliveryTarget) async {
        guard !isSending else { return }
        isSending = true

        // A bundle exported before a mark's OCR lands would lack its nearby text for good.
        for id in ids {
            await pendingOCR[id]?.value
        }
        await reload()
        let outcome = await delivery.deliver(ids, snapshot: snapshot, to: target)
        notice = outcome.notice
        if let bundle = outcome.bundle {
            lastBundle = bundle
        }
        await reload()
        await refreshTivano()
        isSending = false
        // Retention waits while a delivery reads its items' frames and crops; catch up now.
        await applyRetention()
    }

    func openTray() {
        tray?.show()
    }

    func openSettings(tab: SettingsTab? = nil) {
        if let tab {
            selectedSettingsTab = tab
        }
        isShowingSettings = true
        tray?.show()
    }

    func closeSettings() {
        isShowingSettings = false
    }

    func toggleSettings() {
        if tray?.isWindowVisible == true && isShowingSettings {
            closeSettings()
        } else {
            openSettings()
        }
    }

    func checkForUpdates() {
        openSettings(tab: .about)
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
