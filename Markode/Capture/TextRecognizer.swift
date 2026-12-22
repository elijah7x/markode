import CoreGraphics
import Foundation
import MarkodeCore
import Synchronization
import Vision

enum TextRecognizer {
    private nonisolated static let queue = DispatchQueue(
        label: "dev.tivano.Markode.TextRecognizer",
        qos: .utility
    )
    private nonisolated static let didStartWarmUp = Mutex(false)
    private nonisolated static let maxLines = 8

    nonisolated static func warmUp() {
        let shouldRun = didStartWarmUp.withLock { started in
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldRun else { return }
        queue.async {
            autoreleasepool {
                Self.runWarmUp()
            }
        }
    }

    nonisolated static func nearbyText(in image: SendableImage, around rect: PixelRect) async -> [String] {
        guard !Task.isCancelled else { return [] }
        return await withCheckedContinuation { continuation in
            queue.async {
                let lines = autoreleasepool {
                    Self.recognize(in: image, around: rect)
                }
                continuation.resume(returning: lines)
            }
        }
    }

    private nonisolated static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        return request
    }

    private nonisolated static func runWarmUp() {
        let width = 64
        let height = 32
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return
        }
        context.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else {
            return
        }

        let request = makeRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
    }

    private nonisolated static func recognize(in image: SendableImage, around rect: PixelRect) -> [String] {
        let cgImage = image.cgImage
        let imageSize = PixelSize(width: cgImage.width, height: cgImage.height)
        guard let region = rect.clamped(to: imageSize),
              let cropped = ImageRendering.crop(cgImage, to: region, padding: 0) else {
            return []
        }

        let request = makeRequest()
        let handler = VNImageRequestHandler(cgImage: cropped, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results else {
            return []
        }

        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(observations.count, maxLines))

        for observation in observations {
            guard let rawText = observation.topCandidates(1).first?.string else {
                continue
            }
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let clipped = trimmed.count > 80 ? String(trimmed.prefix(80)) : trimmed
            if seen.insert(clipped).inserted {
                result.append(clipped)
                if result.count >= maxLines {
                    break
                }
            }
        }
        return result
    }
}
