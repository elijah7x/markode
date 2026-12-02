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

        let redColor = badgeFillColor
        let lineWidth = max(3.0, (max(canvasW, canvasH) / 640.0).rounded())
        let fontSize = max(14.0, (max(canvasW, canvasH) / 70.0).rounded())
        let font = makeBadgeFont(size: fontSize)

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

            drawPillBadge(
                number: mark.number,
                font: font,
                fontSize: fontSize,
                origin: { badgeSize in
                    var badgeX = boxRect.minX
                    var badgeY = boxRect.maxY
                    if badgeY + badgeSize.height > canvasH {
                        badgeY = boxRect.maxY - badgeSize.height
                    }
                    badgeX = min(max(0.0, badgeX), max(0.0, canvasW - badgeSize.width))
                    badgeY = min(max(0.0, badgeY), max(0.0, canvasH - badgeSize.height))
                    return CGPoint(x: badgeX, y: badgeY)
                },
                in: context
            )
        }

        return context.makeImage()
    }

    /// Lays close-ups out row by row on a light gray sheet, each unscaled under a band holding
    /// its numbered red badge, then downscales so the longest side is at most `maxLongSide`
    /// (never upscales). Returns nil for no cells.
    public static func contactSheet(
        _ cells: [(number: Int, image: CGImage)],
        maxLongSide: Int = 2560
    ) -> CGImage? {
        let count = cells.count
        guard count > 0, maxLongSide > 0 else {
            return nil
        }

        let columns = Int(ceil(sqrt(Double(count))))
        let rows = (count + columns - 1) / columns
        let cellW = cells.map { $0.image.width }.max() ?? 0
        let cellH = cells.map { $0.image.height }.max() ?? 0
        let unit = Double(max(cellW, cellH))
        let gutter = max(16.0, unit / 24.0)
        let band = max(36.0, unit / 10.0)

        let W = Double(columns * cellW) + Double(columns + 1) * gutter
        let H = Double(rows) * (Double(cellH) + band) + Double(rows + 1) * gutter
        let s = min(1.0, Double(maxLongSide) / max(W, H))
        let outW = max(1, Int((W * s).rounded()))
        let outH = max(1, Int((H * s).rounded()))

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

        context.interpolationQuality = .high
        let backgroundColor = CGColor(
            srgbRed: 242.0 / 255.0,
            green: 242.0 / 255.0,
            blue: 247.0 / 255.0,
            alpha: 1.0
        )
        context.setFillColor(backgroundColor)
        context.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let fontSize = CGFloat(0.5 * band * s)
        let font = makeBadgeFont(size: fontSize)

        for (i, cell) in cells.enumerated() {
            let col = i % columns
            let row = i / columns
            let x = gutter + Double(col) * (Double(cellW) + gutter)
            let y = gutter + Double(row) * (Double(cellH) + band + gutter)

            let imgW = CGFloat(Double(cell.image.width) * s)
            let imgH = CGFloat(Double(cell.image.height) * s)
            if imgW > 0, imgH > 0 {
                let imgX = CGFloat(x * s)
                let imgTopY = CGFloat((y + band) * s)
                let imgCGY = canvasH - (imgTopY + imgH)
                context.draw(cell.image, in: CGRect(x: imgX, y: imgCGY, width: imgW, height: imgH))
            }

            let badgeLeftX = CGFloat(x * s)
            let bandMidCGY = canvasH - CGFloat((y + 0.5 * band) * s)
            drawPillBadge(
                number: cell.number,
                font: font,
                fontSize: fontSize,
                origin: { badgeSize in
                    CGPoint(
                        x: badgeLeftX,
                        y: bandMidCGY - badgeSize.height / 2.0
                    )
                },
                in: context
            )
        }

        return context.makeImage()
    }

    private static var badgeFillColor: CGColor {
        CGColor(srgbRed: 1.0, green: 59.0 / 255.0, blue: 48.0 / 255.0, alpha: 1.0)
    }

    private static var badgeTextColor: CGColor {
        CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    private static func makeBadgeFont(size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    private static func drawPillBadge(
        number: Int,
        font: CTFont,
        fontSize: CGFloat,
        origin: (_ badgeSize: CGSize) -> CGPoint,
        in context: CGContext
    ) {
        let whiteColor = badgeTextColor
        let labelText = "\(number)"
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: whiteColor,
        ]
        guard let attributed = CFAttributedStringCreate(
            nil,
            labelText as CFString,
            attributes as CFDictionary
        ) else {
            return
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
        let badgeSize = CGSize(width: badgeWidth, height: badgeHeight)
        let badgeRect = CGRect(origin: origin(badgeSize), size: badgeSize)
        let cornerRadius = min(badgeHeight / 2.0, badgeWidth / 2.0)
        let badgePath = CGPath(
            roundedRect: badgeRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )

        context.saveGState()
        context.setFillColor(badgeFillColor)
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
}
