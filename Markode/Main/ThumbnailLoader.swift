import CoreGraphics
import Foundation
import ImageIO

actor ThumbnailLoader {
    nonisolated static let shared = ThumbnailLoader()

    private let maxEntries = 128
    private var cache: [UUID: SendableImage] = [:]
    private var order: [UUID] = []
    private var inFlight: [UUID: Task<SendableImage?, Never>] = [:]

    init() {}

    func thumbnail(for id: UUID, url: URL, maxPixelSize: Int = 960) async -> SendableImage? {
        if let cached = cache[id] {
            touch(id)
            return cached
        }
        if let existing = inFlight[id] {
            return await existing.value
        }

        let task = Task.detached(priority: .utility) {
            Self.downsample(at: url, maxPixelSize: maxPixelSize)
        }
        inFlight[id] = task
        let loaded = await task.value
        inFlight[id] = nil

        if let loaded {
            insert(loaded, for: id)
        }
        return loaded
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
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            cache[oldest] = nil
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
