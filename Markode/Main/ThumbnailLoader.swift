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

    private let maxEntries = 96
    private let warningMaxEntries = 24
    private var cache: [UUID: SendableImage] = [:]
    private var order: [UUID] = []
    private var inFlight: [UUID: Task<SendableImage?, Never>] = [:]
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
            Task {
                await self?.handleMemoryPressure(isCritical: isCritical, isWarning: isWarning)
            }
        }
        source.resume()
    }

    deinit {
        memoryPressureSource.cancel()
    }

    func thumbnail(for id: UUID, url: URL, maxPixelSize: Int = 560) async -> LoadResult {
        if let cached = cache[id] {
            touch(id)
            return .loaded(cached)
        }
        if let existing = inFlight[id] {
            if let loaded = await existing.value {
                return .loaded(loaded)
            }
            return (existing.isCancelled || Task.isCancelled) ? .canceled : .failed
        }

        let task = Task.detached(priority: .utility) { () -> SendableImage? in
            guard !Task.isCancelled else { return nil }
            let image = Self.downsample(at: url, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return nil }
            return image
        }
        inFlight[id] = task
        let loaded = await task.value
        if inFlight[id] == task {
            inFlight[id] = nil
        }

        if task.isCancelled || Task.isCancelled {
            return .canceled
        }
        guard let loaded else {
            return .failed
        }
        insert(loaded, for: id)
        return .loaded(loaded)
    }

    func evict(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        for id in idSet {
            inFlight.removeValue(forKey: id)?.cancel()
            cache.removeValue(forKey: id)
        }
        order.removeAll { idSet.contains($0) }
    }

    func removeAll() {
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        cache.removeAll()
        order.removeAll()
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
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0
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
        ) else {
            return nil
        }
        return SendableImage(cgImage: cgImage)
    }
}
