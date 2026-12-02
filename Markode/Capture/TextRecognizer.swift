import CoreGraphics
import Foundation
import MarkodeCore
import Vision

enum TextRecognizer {
    static func warmUp() {
        Task.detached(priority: .utility) {
            Self.runWarmUp()
        }
    }

    nonisolated static func nearbyText(in image: SendableImage, around rect: PixelRect) async -> [String] {
        let priority = Task.currentPriority
        return await Task.detached(priority: priority) {
            Self.recognize(in: image, around: rect)
        }.value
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
        let expansion = max(40, max(rect.width, rect.height) / 2)
        guard let region = rect.expanded(by: expansion).clamped(to: imageSize),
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

        struct Candidate {
            let text: String
            let isInside: Bool
            let distanceSquared: Double
        }

        let rectMidX = Double(rect.midX)
        let rectMidY = Double(rect.midY)
        let regionWidth = Double(region.width)
        let regionHeight = Double(region.height)
        let regionOriginX = Double(region.x)
        let regionOriginY = Double(region.y)

        var candidates: [Candidate] = []
        candidates.reserveCapacity(observations.count)

        for observation in observations {
            guard let rawText = observation.topCandidates(1).first?.string else {
                continue
            }
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let clipped = trimmed.count > 80 ? String(trimmed.prefix(80)) : trimmed
            let box = observation.boundingBox

            // Vision bounding boxes use a bottom-left origin in [0, 1].
            let frameCenterX = regionOriginX + Double(box.midX) * regionWidth
            let frameCenterY = regionOriginY + (1.0 - Double(box.midY)) * regionHeight

            let px = Int(frameCenterX.rounded(.down))
            let py = Int(frameCenterY.rounded(.down))
            let inside = rect.contains(x: px, y: py)

            let dx = frameCenterX - rectMidX
            let dy = frameCenterY - rectMidY
            let distanceSquared = dx * dx + dy * dy

            candidates.append(
                Candidate(
                    text: clipped,
                    isInside: inside,
                    distanceSquared: distanceSquared
                )
            )
        }

        candidates.sort { lhs, rhs in
            if lhs.isInside != rhs.isInside {
                return lhs.isInside && !rhs.isInside
            }
            return lhs.distanceSquared < rhs.distanceSquared
        }

        var seen = Set<String>()
        var result: [String] = []
        for candidate in candidates {
            if seen.insert(candidate.text).inserted {
                result.append(candidate.text)
                if result.count >= 8 {
                    break
                }
            }
        }
        return result
    }
}
