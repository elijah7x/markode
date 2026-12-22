import CoreGraphics
import Dispatch
import Foundation
import ImageIO

actor ThumbnailLoader {
    nonisolated enum LoadResult: Sendable {
        case loaded(SendableImage)
        case canceled
        case failed
    }

    nonisolated static let shared = ThumbnailLoader()

    private struct InFlightEntry {
        let id: UUID
        let task: Task<SendableImage?, Never>
        var waiters: Set<UUID>
    }

    private let maxEntries = 96
    private let warningMaxEntries = 24
    private var cache: [UUID: SendableImage] = [:]
    private var order: [UUID] = []
    private var inFlight: [UUID: InFlightEntry] = [:]
    private let memoryPressureSource: any DispatchSourceMemoryPressure

    init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .global(qos: .utility)
        )
        self.memoryPressureSource = source
        source.setEventHandler { [weak self] in
            let event = source.data
            let isCritical = event.contains(.critical)
            let isWarning = event.contains(.warning)
            Task.detached(priority: .utility) {
                await self?.handleMemoryPressure(isCritical: isCritical, isWarning: isWarning)
            }
        }
        source.resume()
    }

    deinit {
        memoryPressureSource.cancel()
    }

    func thumbnail(for id: UUID, url: URL, maxPixelSize: Int = 560) async -> LoadResult {
        guard !Task.isCancelled else {
            return .canceled
        }
        if let cached = cache[id] {
            touch(id)
            return .loaded(cached)
        }

        let waiterID = UUID()
        let entryID: UUID
        let task: Task<SendableImage?, Never>

        if var existing = inFlight[id] {
            existing.waiters.insert(waiterID)
            inFlight[id] = existing
            entryID = existing.id
            task = existing.task
        } else {
            let newEntryID = UUID()
            let decodeTask = Task.detached(priority: .utility) { () -> SendableImage? in
                guard !Task.isCancelled else { return nil }
                let image = Self.downsample(at: url, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled else { return nil }
                return image
            }
            inFlight[id] = InFlightEntry(
                id: newEntryID,
                task: decodeTask,
                waiters: [waiterID]
            )
            entryID = newEntryID
            task = decodeTask
        }

        let loaded = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task.detached(priority: .utility) {
                await self.cancelWaiter(waiterID, for: id, entryID: entryID)
            }
        }

        completeWaiter(waiterID, for: id, entryID: entryID, loaded: loaded)

        if Task.isCancelled {
            return .canceled
        }
        if let loaded {
            return .loaded(loaded)
        }
        return task.isCancelled ? .canceled : .failed
    }

    func evict(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        for id in idSet {
            inFlight.removeValue(forKey: id)?.task.cancel()
            cache.removeValue(forKey: id)
        }
        order.removeAll { idSet.contains($0) }
    }

    func removeAll() {
        for entry in inFlight.values {
            entry.task.cancel()
        }
        inFlight.removeAll()
        cache.removeAll()
        order.removeAll()
    }

    private func cancelWaiter(_ waiterID: UUID, for id: UUID, entryID: UUID) {
        guard var entry = inFlight[id], entry.id == entryID else { return }
        entry.waiters.remove(waiterID)
        if entry.waiters.isEmpty {
            inFlight.removeValue(forKey: id)
            entry.task.cancel()
        } else {
            inFlight[id] = entry
        }
    }

    private func completeWaiter(
        _ waiterID: UUID,
        for id: UUID,
        entryID: UUID,
        loaded: SendableImage?
    ) {
        // An evicted entry is gone from `inFlight`; its late result must not re-enter the cache.
        guard var entry = inFlight[id], entry.id == entryID else { return }
        if let loaded {
            insert(loaded, for: id)
        }
        entry.waiters.remove(waiterID)
        if loaded != nil || entry.waiters.isEmpty {
            inFlight.removeValue(forKey: id)
        } else {
            inFlight[id] = entry
        }
    }

    private func handleMemoryPressure(isCritical: Bool, isWarning: Bool) {
        if isCritical {
            trim(to: 0)
        } else if isWarning {
            trim(to: warningMaxEntries)
        }
    }

    private func touch(_ id: UUID) {
        if let index = order.firstIndex(of: id) {
            order.remove(at: index)
        }
        order.append(id)
    }

    private func insert(_ image: SendableImage, for id: UUID) {
        cache[id] = image
        touch(id)
        trim(to: maxEntries)
    }

    private func trim(to limit: Int) {
        let target = max(0, limit)
        while order.count > target {
            let oldest = order.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private nonisolated static func downsample(at url: URL, maxPixelSize: Int) -> SendableImage? {
        guard !Task.isCancelled else { return nil }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              !Task.isCancelled
        else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions as CFDictionary
        ), !Task.isCancelled else {
            return nil
        }
        return SendableImage(cgImage: cgImage)
    }
}
