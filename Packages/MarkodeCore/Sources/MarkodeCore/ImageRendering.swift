import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct OverviewMark: Hashable, Sendable {
    public var number: Int
    /// In the source image's pixels.
    public var rect: PixelRect
    /// In the source image's pixels.
    public var annotations: [FragmentAnnotation]

    public init(number: Int, rect: PixelRect, annotations: [FragmentAnnotation] = []) {
        self.number = number
        self.rect = rect
        self.annotations = annotations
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

    /// Pixelates (mosaics) each rectangle in top-left frame pixels into a new sRGB image.
    /// Empty or out-of-bounds rectangles are ignored; returns `image` unchanged when no pixels are covered.
    public static func pixelated(
        _ image: CGImage,
        rects: [PixelRect],
        blockSize: Int = 16
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else {
            return nil
        }

        let imageSize = PixelSize(width: width, height: height)
        let clampedRects = rects.compactMap { $0.clamped(to: imageSize) }
        guard !clampedRects.isEmpty else {
            return image
        }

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
            return nil
        }

        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let rawData = context.data else {
            return nil
        }

        // CGBitmapContext backing memory stores rows top-to-bottom: row 0 corresponds to top-left y = 0.
        let bytesPerRow = context.bytesPerRow
        let buffer = rawData.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        let step = max(2, blockSize)

        for rect in clampedRects {
            let xStart = rect.x
            let xEnd = rect.x + rect.width
            let yStart = rect.y
            let yEnd = rect.y + rect.height

            var by = yStart
            while by < yEnd {
                let blockMaxY = min(by + step, yEnd)
                var bx = xStart
                while bx < xEnd {
                    let blockMaxX = min(bx + step, xEnd)
                    let count = (blockMaxX - bx) * (blockMaxY - by)
                    var sumR = 0
                    var sumG = 0
                    var sumB = 0
                    var sumA = 0

                    for py in by..<blockMaxY {
                        let rowOffset = py * bytesPerRow
                        for px in bx..<blockMaxX {
                            let offset = rowOffset + px * 4
                            sumR += Int(buffer[offset])
                            sumG += Int(buffer[offset + 1])
                            sumB += Int(buffer[offset + 2])
                            sumA += Int(buffer[offset + 3])
                        }
                    }

                    let half = count / 2
                    let avgR = UInt8((sumR + half) / count)
                    let avgG = UInt8((sumG + half) / count)
                    let avgB = UInt8((sumB + half) / count)
                    let avgA = UInt8((sumA + half) / count)

                    for py in by..<blockMaxY {
                        let rowOffset = py * bytesPerRow
                        for px in bx..<blockMaxX {
                            let offset = rowOffset + px * 4
                            buffer[offset] = avgR
                            buffer[offset + 1] = avgG
                            buffer[offset + 2] = avgB
                            buffer[offset + 3] = avgA
                        }
                    }

                    bx = blockMaxX
                }
                by = blockMaxY
            }
        }

        return context.makeImage()
    }

    /// Computes the crop bounds enclosing `markRect` and all `annotations`, padded and clamped to `imageSize`.
    public static func cropBounds(
        markRect: PixelRect,
        annotations: [FragmentAnnotation],
        padding: Int,
        imageSize: PixelSize
    ) -> PixelRect? {
        var union = markRect
        for annotation in annotations {
            if let annRect = annotation.boundingRect {
                union = union.union(annRect)
            }
        }
        return union.expanded(by: padding).clamped(to: imageSize)
    }

    /// Renders a padded close-up crop with `annotations` drawn on top. Downscales only when the
    /// cropped region exceeds `maxLongSide` (never upscales).
    public static func annotatedCrop(
        _ image: CGImage,
        markRect: PixelRect,
        annotations: [FragmentAnnotation],
        padding: Int,
        maxLongSide: Int = 2560
    ) -> CGImage? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > 0, srcH > 0, maxLongSide > 0 else {
            return nil
        }

        let imageSize = PixelSize(width: srcW, height: srcH)
        guard let cropRect = cropBounds(
            markRect: markRect,
            annotations: annotations,
            padding: padding,
            imageSize: imageSize
        ),
            let cropped = image.cropping(to: cropRect.cgRect)
        else {
            return nil
        }

        if annotations.isEmpty, max(cropped.width, cropped.height) <= maxLongSide {
            return cropped
        }

        let s = min(1.0, Double(maxLongSide) / Double(max(cropRect.width, cropRect.height)))
        let outW = max(1, Int((Double(cropRect.width) * s).rounded()))
        let outH = max(1, Int((Double(cropRect.height) * s).rounded()))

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
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        if !annotations.isEmpty {
            drawAnnotations(
                annotations,
                originX: cropRect.x,
                originY: cropRect.y,
                scale: scale,
                canvasHeight: canvasH,
                in: context
            )

            let baseCrop = markRect.expanded(by: padding).clamped(to: imageSize)
            if !markRect.isEmpty, cropRect != baseCrop {
                let lineWidth = max(3.0, (max(canvasW, canvasH) / 640.0).rounded())
                drawMarkBox(
                    markRect,
                    originX: cropRect.x,
                    originY: cropRect.y,
                    scale: scale,
                    canvasHeight: canvasH,
                    lineWidth: lineWidth,
                    in: context
                )
            }
        }

        return context.makeImage()
    }

    /// Draws every mark's annotations first, then every mark as a blue numbered box on top,
    /// downscaling so the longest side is at most `maxLongSide` (never upscales). Returns a new sRGB image.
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

        let lineWidth = max(3.0, (max(canvasW, canvasH) / 640.0).rounded())
        let fontSize = max(14.0, (max(canvasW, canvasH) / 70.0).rounded())
        let font = makeBadgeFont(size: fontSize)

        // Pass 1: draw all fragment annotations beneath primary mark boxes and badges.
        for mark in marks where !mark.annotations.isEmpty {
            drawAnnotations(
                mark.annotations,
                originX: 0,
                originY: 0,
                scale: scale,
                canvasHeight: canvasH,
                in: context
            )
        }

        // Pass 2: draw primary blue boxes and numbered pill badges on top.
        for mark in marks {
            guard let boxRect = drawMarkBox(
                mark.rect,
                originX: 0,
                originY: 0,
                scale: scale,
                canvasHeight: canvasH,
                lineWidth: lineWidth,
                in: context
            ) else {
                continue
            }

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
    /// its numbered blue badge, then downscales so the longest side is at most `maxLongSide`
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
        CGColor(srgbRed: 46.0 / 255.0, green: 122.0 / 255.0, blue: 230.0 / 255.0, alpha: 1.0)
    }

    private static var badgeTextColor: CGColor {
        CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    private static var annotationHighlightColor: CGColor {
        CGColor(srgbRed: 255.0 / 255.0, green: 214.0 / 255.0, blue: 10.0 / 255.0, alpha: 0.38)
    }

    private static var annotationRectColor: CGColor {
        CGColor(srgbRed: 242.0 / 255.0, green: 153.0 / 255.0, blue: 50.0 / 255.0, alpha: 1.0)
    }

    private static var annotationArrowColor: CGColor {
        CGColor(srgbRed: 235.0 / 255.0, green: 77.0 / 255.0, blue: 61.0 / 255.0, alpha: 1.0)
    }

    @discardableResult
    private static func drawMarkBox(
        _ rect: PixelRect,
        originX: Int,
        originY: Int,
        scale: CGFloat,
        canvasHeight: CGFloat,
        lineWidth: CGFloat,
        in context: CGContext
    ) -> CGRect? {
        guard !rect.isEmpty else { return nil }
        let sx = CGFloat(rect.x - originX) * scale
        let sy = CGFloat(rect.y - originY) * scale
        let sw = CGFloat(rect.width) * scale
        let sh = CGFloat(rect.height) * scale
        guard sw > 0, sh > 0 else { return nil }

        let cgY = canvasHeight - (sy + sh)
        let boxRect = CGRect(x: sx, y: cgY, width: sw, height: sh)

        context.saveGState()
        context.setStrokeColor(badgeFillColor)
        let effectiveLineWidth = min(lineWidth, max(1.0, min(sw, sh)))
        context.setLineWidth(effectiveLineWidth)
        let inset = effectiveLineWidth / 2.0
        let strokeRect = (sw > effectiveLineWidth && sh > effectiveLineWidth)
            ? boxRect.insetBy(dx: inset, dy: inset)
            : boxRect
        context.stroke(strokeRect)
        context.restoreGState()
        return boxRect
    }

    private static func drawAnnotations(
        _ annotations: [FragmentAnnotation],
        originX: Int,
        originY: Int,
        scale: CGFloat,
        canvasHeight: CGFloat,
        in context: CGContext
    ) {
        func toCGPoint(_ point: PixelPoint) -> CGPoint {
            CGPoint(
                x: CGFloat(point.x - originX) * scale,
                y: canvasHeight - CGFloat(point.y - originY) * scale
            )
        }

        for annotation in annotations {
            switch annotation {
            case let .highlight(points):
                guard !points.isEmpty else { continue }
                let strokeWidth = max(6.0, 18.0 * scale)
                context.saveGState()
                if points.count == 1 {
                    let center = toCGPoint(points[0])
                    let radius = strokeWidth / 2.0
                    context.setFillColor(annotationHighlightColor)
                    context.fillEllipse(
                        in: CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: strokeWidth,
                            height: strokeWidth
                        )
                    )
                } else {
                    let path = CGMutablePath()
                    path.move(to: toCGPoint(points[0]))
                    for point in points.dropFirst() {
                        path.addLine(to: toCGPoint(point))
                    }
                    context.setStrokeColor(annotationHighlightColor)
                    context.setLineWidth(strokeWidth)
                    context.setLineCap(.round)
                    context.setLineJoin(.round)
                    context.addPath(path)
                    context.strokePath()
                }
                context.restoreGState()

            case let .rect(rect):
                guard !rect.isEmpty else { continue }
                let sx = CGFloat(rect.x - originX) * scale
                let sy = CGFloat(rect.y - originY) * scale
                let sw = CGFloat(rect.width) * scale
                let sh = CGFloat(rect.height) * scale
                guard sw > 0, sh > 0 else { continue }

                let cgY = canvasHeight - (sy + sh)
                let cgRect = CGRect(x: sx, y: cgY, width: sw, height: sh)
                let baseLineWidth = max(1.5, 2.5 * scale)
                let effectiveLineWidth = min(baseLineWidth, max(1.0, min(sw, sh)))
                let inset = effectiveLineWidth / 2.0
                let strokeRect = (sw > effectiveLineWidth && sh > effectiveLineWidth)
                    ? cgRect.insetBy(dx: inset, dy: inset)
                    : cgRect
                let cornerRadius = min(
                    max(2.0, 4.0 * scale),
                    min(strokeRect.width, strokeRect.height) / 2.0
                )
                let path = CGPath(
                    roundedRect: strokeRect,
                    cornerWidth: cornerRadius,
                    cornerHeight: cornerRadius,
                    transform: nil
                )
                let dashOn = max(4.0, 8.0 * scale)
                let dashOff = max(2.5, 5.0 * scale)

                context.saveGState()
                context.setStrokeColor(annotationRectColor)
                context.setLineWidth(effectiveLineWidth)
                context.setLineDash(phase: 0, lengths: [dashOn, dashOff])
                context.addPath(path)
                context.strokePath()
                context.restoreGState()

            case let .arrow(from, to):
                let start = toCGPoint(from)
                let end = toCGPoint(to)
                let dx = end.x - start.x
                let dy = end.y - start.y
                let length = CGFloat(hypot(Double(dx), Double(dy)))
                let shaftWidth = max(2.5, 4.0 * scale)

                context.saveGState()
                if !length.isFinite || length < 1e-3 {
                    let radius = shaftWidth / 2.0
                    context.setFillColor(annotationArrowColor)
                    context.fillEllipse(
                        in: CGRect(
                            x: end.x - radius,
                            y: end.y - radius,
                            width: shaftWidth,
                            height: shaftWidth
                        )
                    )
                } else {
                    let ux = dx / length
                    let uy = dy / length
                    let px = -uy
                    let py = ux
                    let headLength = min(max(10.0, 18.0 * scale), length)
                    let headHalfWidth = headLength * 0.48
                    let effectiveShaftWidth = min(shaftWidth, headHalfWidth * 1.1)
                    let shorten = min(length, max(headLength * 0.75, effectiveShaftWidth * 0.6))

                    if length - shorten > 0.5 {
                        let shaftEnd = CGPoint(
                            x: end.x - ux * shorten,
                            y: end.y - uy * shorten
                        )
                        context.setStrokeColor(annotationArrowColor)
                        context.setLineWidth(effectiveShaftWidth)
                        context.setLineCap(.round)
                        context.move(to: start)
                        context.addLine(to: shaftEnd)
                        context.strokePath()
                    }

                    let baseCenter = CGPoint(
                        x: end.x - ux * headLength,
                        y: end.y - uy * headLength
                    )
                    let wingLeft = CGPoint(
                        x: baseCenter.x + px * headHalfWidth,
                        y: baseCenter.y + py * headHalfWidth
                    )
                    let wingRight = CGPoint(
                        x: baseCenter.x - px * headHalfWidth,
                        y: baseCenter.y - py * headHalfWidth
                    )
                    context.setFillColor(annotationArrowColor)
                    context.beginPath()
                    context.move(to: end)
                    context.addLine(to: wingLeft)
                    context.addLine(to: wingRight)
                    context.closePath()
                    context.fillPath()
                }
                context.restoreGState()
            }
        }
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
