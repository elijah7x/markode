import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct OverviewMark: Hashable, Sendable {
    public var number: Int
    /// In the source image's pixels.
    public var rect: PixelRect

    public init(number: Int, rect: PixelRect) {
        self.number = number
        self.rect = rect
    }
}

public enum ImageRendering {
    public static func pngData(_ image: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }

    public static func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0
        else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func loadImage(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// `rect` grown by `padding` pixels on every side and clamped to the image; nil when empty.
    public static func crop(_ image: CGImage, to rect: PixelRect, padding: Int) -> CGImage? {
        let imageSize = PixelSize(width: image.width, height: image.height)
        guard let clamped = rect.expanded(by: padding).clamped(to: imageSize) else {
            return nil
        }
        return image.cropping(to: clamped.cgRect)
    }

    /// Draws every mark as a red numbered box and downscales so the longest side is at most
    /// `maxLongSide` (never upscales). Returns a new sRGB image.
    public static func annotatedOverview(
        _ image: CGImage,
        marks: [OverviewMark],
        maxLongSide: Int = 2560
    ) -> CGImage? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > 0, srcH > 0, maxLongSide > 0 else {
            return nil
        }

        let s = min(1.0, Double(maxLongSide) / Double(max(srcW, srcH)))
        let outW = max(1, Int((Double(srcW) * s).rounded()))
        let outH = max(1, Int((Double(srcH) * s).rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: outW,
                  height: outH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }

        let canvasW = CGFloat(outW)
        let canvasH = CGFloat(outH)
        let scale = CGFloat(s)

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let redColor = CGColor(srgbRed: 1.0, green: 59.0 / 255.0, blue: 48.0 / 255.0, alpha: 1.0)
        let whiteColor = CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        let lineWidth = max(3.0, (max(canvasW, canvasH) / 640.0).rounded())
        let fontSize = max(14.0, (max(canvasW, canvasH) / 70.0).rounded())
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)

        for mark in marks {
            guard !mark.rect.isEmpty else { continue }
            let sx = CGFloat(mark.rect.x) * scale
            let sy = CGFloat(mark.rect.y) * scale
            let sw = CGFloat(mark.rect.width) * scale
            let sh = CGFloat(mark.rect.height) * scale
            guard sw > 0, sh > 0 else { continue }

            let cgY = canvasH - (sy + sh)
            let boxRect = CGRect(x: sx, y: cgY, width: sw, height: sh)

            context.saveGState()
            context.setStrokeColor(redColor)
            let effectiveLineWidth = min(lineWidth, max(1.0, min(sw, sh)))
            context.setLineWidth(effectiveLineWidth)
            let inset = effectiveLineWidth / 2.0
            let strokeRect = (sw > effectiveLineWidth && sh > effectiveLineWidth)
                ? boxRect.insetBy(dx: inset, dy: inset)
                : boxRect
            context.stroke(strokeRect)
            context.restoreGState()

            let labelText = "\(mark.number)"
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: whiteColor,
            ]
            guard let attributed = CFAttributedStringCreate(
                nil,
                labelText as CFString,
                attributes as CFDictionary
            ) else {
                continue
            }
            let line = CTLineCreateWithAttributedString(attributed)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let typographicWidth = CGFloat(
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            )
            let capHeight = CTFontGetCapHeight(font)
            let padX = 0.5 * fontSize
            let padY = 0.25 * fontSize
            let badgeHeight = max(1.0, capHeight + 2.0 * padY)
            let badgeWidth = max(badgeHeight, typographicWidth + 2.0 * padX)

            var badgeX = boxRect.minX
            var badgeY = boxRect.maxY
            if badgeY + badgeHeight > canvasH {
                badgeY = boxRect.maxY - badgeHeight
            }
            badgeX = min(max(0.0, badgeX), max(0.0, canvasW - badgeWidth))
            badgeY = min(max(0.0, badgeY), max(0.0, canvasH - badgeHeight))

            let badgeRect = CGRect(x: badgeX, y: badgeY, width: badgeWidth, height: badgeHeight)
            let cornerRadius = min(badgeHeight / 2.0, badgeWidth / 2.0)
            let badgePath = CGPath(
                roundedRect: badgeRect,
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )

            context.saveGState()
            context.setFillColor(redColor)
            context.addPath(badgePath)
            context.fillPath()

            let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let penX: CGFloat
            let penY: CGFloat
            if !glyphBounds.isNull, !glyphBounds.isEmpty {
                penX = badgeRect.midX - glyphBounds.midX
                penY = badgeRect.midY - glyphBounds.midY
            } else {
                penX = badgeRect.minX + padX
                penY = badgeRect.minY + padY + descent
            }
            context.setFillColor(whiteColor)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: penX, y: penY)
            CTLineDraw(line, context)
            context.restoreGState()
        }

        return context.makeImage()
    }
}
