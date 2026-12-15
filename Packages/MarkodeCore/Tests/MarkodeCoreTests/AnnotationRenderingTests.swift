import CoreGraphics
import Foundation
import Testing
@testable import MarkodeCore

/// One premultiplied 8-bit sRGB pixel.
struct RGBA8: Equatable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    static let red = RGBA8(r: 255, g: 0, b: 0, a: 255)
    static let green = RGBA8(r: 0, g: 255, b: 0, a: 255)
    static let blue = RGBA8(r: 0, g: 0, b: 255, a: 255)
    static let white = RGBA8(r: 255, g: 255, b: 255, a: 255)
    static let black = RGBA8(r: 0, g: 0, b: 0, a: 255)
    /// Box and badge fill of `ImageRendering.annotatedOverview`: sRGB (46, 122, 230).
    static let badgeBlue = RGBA8(r: 46, g: 122, b: 230, a: 255)

    /// Every colour channel within `tolerance`; alpha must match exactly.
    func isNear(_ other: RGBA8, tolerance: Int = 2) -> Bool {
        abs(Int(r) - Int(other.r)) <= tolerance
            && abs(Int(g) - Int(other.g)) <= tolerance
            && abs(Int(b) - Int(other.b)) <= tolerance
            && a == other.a
    }

    /// Unchanged white fixture background (annotation strokes are never near-white).
    var isBackground: Bool {
        r >= 248 && g >= 248 && b >= 248
    }

    var isInked: Bool {
        !isBackground
    }

    var isBadgeBlue: Bool {
        isNear(.badgeBlue, tolerance: 3)
    }

    /// What a block of the red/blue checkerboard averages to once pixelated: neither colour survived.
    /// Wide enough to absorb resampling ringing, tight enough to reject a point-sampled block.
    var isRedBlueBlend: Bool {
        a == 255 && r >= 32 && r <= 223 && b >= 32 && b <= 223 && g <= 64
    }
}

/// Rasterized pixels of a `CGImage`: premultiplied RGBA, row 0 = top row and column 0 = left column,
/// so `(x, y)` indexes share `PixelRect`'s top-left origin.
struct RGBAImage {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    /// Builds an sRGB image from a per-pixel fill given in top-left pixel coordinates.
    static func make(width: Int, height: Int, fill: (_ x: Int, _ y: Int) -> RGBA8) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let px = fill(x, y)
                pixels[offset] = px.r
                pixels[offset + 1] = px.g
                pixels[offset + 2] = px.b
                pixels[offset + 3] = px.a
            }
        }
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try pixels.withUnsafeMutableBytes { rawBuffer -> CGImage in
            let context = try #require(
                CGContext(
                    data: rawBuffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            )
            return try #require(context.makeImage())
        }
    }

    /// Draws `image` 1:1 into an sRGB RGBA bitmap context and returns its pixels.
    static func read(_ image: CGImage) throws -> RGBAImage {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drawn)
        return RGBAImage(width: width, height: height, pixels: pixels)
    }

    subscript(x: Int, y: Int) -> RGBA8 {
        let offset = (y * width + x) * 4
        return RGBA8(
            r: pixels[offset],
            g: pixels[offset + 1],
            b: pixels[offset + 2],
            a: pixels[offset + 3]
        )
    }

    /// Number of pixels of `rect` (clamped to the image) satisfying `predicate`.
    func count(in rect: PixelRect, where predicate: (RGBA8) -> Bool) -> Int {
        let minX = max(rect.x, 0)
        let minY = max(rect.y, 0)
        let maxX = min(rect.x + rect.width, width)
        let maxY = min(rect.y + rect.height, height)
        guard minX < maxX, minY < maxY else { return 0 }
        var result = 0
        for y in minY..<maxY {
            for x in minX..<maxX where predicate(self[x, y]) {
                result += 1
            }
        }
        return result
    }

    /// Whether any pixel in the (2·radius + 1)² square centred on (x, y) satisfies `predicate`.
    func hasMatch(
        nearX x: Int,
        y: Int,
        radius: Int = 1,
        where predicate: (RGBA8) -> Bool
    ) -> Bool {
        count(
            in: PixelRect(x: x - radius, y: y - radius, width: 2 * radius + 1, height: 2 * radius + 1),
            where: predicate
        ) > 0
    }
}

private func hasInk(_ image: RGBAImage, atX x: Int, y: Int) -> Bool {
    image.hasMatch(nearX: x, y: y, where: { $0.isInked })
}

private func isBlank(_ image: RGBAImage, atX x: Int, y: Int) -> Bool {
    !image.hasMatch(nearX: x, y: y, where: { $0.isInked })
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Suite
struct AnnotationRenderingTests {
    private func makeCheckerboardImage() throws -> CGImage {
        try RGBAImage.make(width: 64, height: 64) { x, y in
            guard x < 32, y < 32 else { return .green }
            return (x + y).isMultiple(of: 2) ? .red : .blue
        }
    }

    private func makeWhiteImage(width: Int, height: Int) throws -> CGImage {
        try RGBAImage.make(width: width, height: height) { _, _ in .white }
    }

    // MARK: Geometry

    @Test
    func pixelPointInitAndConversion() {
        let point = PixelPoint(x: 3, y: 4)
        #expect(point.x == 3)
        #expect(point.y == 4)
        #expect(point.cgPoint == CGPoint(x: 3, y: 4))

        #expect(PixelPoint(CGPoint(x: 7, y: -2)) == PixelPoint(x: 7, y: -2))
        #expect(PixelPoint(CGPoint(x: 0, y: 0)) == PixelPoint(x: 0, y: 0))
        #expect(PixelPoint(CGPoint(x: 3, y: 4)).cgPoint == CGPoint(x: 3, y: 4))
        #expect(PixelPoint(x: 0, y: 0).cgPoint == CGPoint(x: 0, y: 0))

        // Non-finite input collapses to the origin instead of trapping on Int conversion.
        #expect(PixelPoint(CGPoint(x: CGFloat.nan, y: CGFloat.nan)) == PixelPoint(x: 0, y: 0))
        #expect(PixelPoint(CGPoint(x: CGFloat.infinity, y: CGFloat.infinity)) == PixelPoint(x: 0, y: 0))
        #expect(PixelPoint(CGPoint(x: -CGFloat.infinity, y: 0)) == PixelPoint(x: 0, y: 0))
        #expect(PixelPoint(CGPoint(x: 12, y: CGFloat.nan)) == PixelPoint(x: 0, y: 0))
    }

    @Test
    func pixelRectUnionEmptyOverlappingAndDisjoint() {
        let rect = PixelRect(x: 10, y: 10, width: 20, height: 20)
        let empty = PixelRect(x: 0, y: 0, width: 0, height: 0)

        // An empty operand yields the other one unchanged, so the union is never empty by accident.
        #expect(empty.union(rect) == rect)
        #expect(rect.union(empty) == rect)
        #expect(empty.union(empty) == empty)
        // An off-origin empty rect must not pull the union toward its origin.
        #expect(PixelRect(x: 500, y: 500, width: 0, height: 0).union(rect) == rect)
        #expect(rect.union(PixelRect(x: 500, y: 500, width: 0, height: 0)) == rect)
        #expect(PixelRect(x: 3, y: 4, width: -1, height: 10).union(rect) == rect)
        #expect(rect.union(PixelRect(x: 3, y: 4, width: 10, height: 0)) == rect)

        // Overlapping
        #expect(
            rect.union(PixelRect(x: 20, y: 20, width: 20, height: 20))
                == PixelRect(x: 10, y: 10, width: 30, height: 30)
        )
        // Contained
        #expect(rect.union(PixelRect(x: 12, y: 14, width: 5, height: 5)) == rect)
        // Touching edges
        #expect(
            rect.union(PixelRect(x: 30, y: 10, width: 10, height: 20))
                == PixelRect(x: 10, y: 10, width: 30, height: 20)
        )
        // Disjoint
        #expect(
            PixelRect(x: 0, y: 0, width: 10, height: 10)
                .union(PixelRect(x: 100, y: 50, width: 10, height: 10))
                == PixelRect(x: 0, y: 0, width: 110, height: 60)
        )
        // Negative coordinates
        #expect(
            PixelRect(x: -5, y: -5, width: 10, height: 10)
                .union(PixelRect(x: 0, y: 0, width: 10, height: 10))
                == PixelRect(x: -5, y: -5, width: 15, height: 15)
        )
    }

    // MARK: FragmentAnnotation

    @Test
    func fragmentAnnotationBoundingRect() {
        let upRight = FragmentAnnotation.arrow(from: PixelPoint(x: 10, y: 20), to: PixelPoint(x: 30, y: 5))
        #expect(upRight.boundingRect == PixelRect(x: 10, y: 5, width: 20, height: 15))
        // Direction does not matter.
        let downLeft = FragmentAnnotation.arrow(from: PixelPoint(x: 30, y: 5), to: PixelPoint(x: 10, y: 20))
        #expect(downLeft.boundingRect == PixelRect(x: 10, y: 5, width: 20, height: 15))
        // Negative coordinates are kept as-is.
        let negative = FragmentAnnotation.arrow(from: PixelPoint(x: -4, y: 0), to: PixelPoint(x: 6, y: -3))
        #expect(negative.boundingRect == PixelRect(x: -4, y: -3, width: 10, height: 3))

        let box = FragmentAnnotation.rect(PixelRect(x: 7, y: 9, width: 30, height: 40))
        #expect(box.boundingRect == PixelRect(x: 7, y: 9, width: 30, height: 40))

        let polygon = FragmentAnnotation.highlight(points: [
            PixelPoint(x: 10, y: 20),
            PixelPoint(x: 30, y: 5),
            PixelPoint(x: 20, y: 40),
        ])
        #expect(polygon.boundingRect == PixelRect(x: 10, y: 5, width: 20, height: 35))

        // Nothing to enclose yields nil rather than an empty rect.
        #expect(FragmentAnnotation.rect(PixelRect(x: 0, y: 0, width: 0, height: 0)).boundingRect == nil)
        #expect(FragmentAnnotation.rect(PixelRect(x: 3, y: 4, width: 10, height: 0)).boundingRect == nil)
        #expect(FragmentAnnotation.highlight(points: []).boundingRect == nil)
    }

    @Test
    func fragmentAnnotationEncodesFlatKindDiscriminatorAndRoundTrips() throws {
        let arrow = FragmentAnnotation.arrow(from: PixelPoint(x: 10, y: 20), to: PixelPoint(x: 30, y: 5))
        let reversed = FragmentAnnotation.arrow(from: PixelPoint(x: 30, y: 5), to: PixelPoint(x: 10, y: 20))
        let rect = FragmentAnnotation.rect(PixelRect(x: 1, y: 2, width: 30, height: 40))
        let highlight = FragmentAnnotation.highlight(points: [PixelPoint(x: 1, y: 1), PixelPoint(x: 5, y: 9)])

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        // Flat discriminator: `kind` sits beside the payload, never inside a nested case wrapper.
        let arrowJSON = try jsonObject(try encoder.encode(arrow))
        #expect(Set(arrowJSON.keys) == ["kind", "from", "to"])
        #expect(arrowJSON["kind"] as? String == "arrow")
        let from = try #require(arrowJSON["from"] as? [String: Int])
        #expect(from == ["x": 10, "y": 20])
        let to = try #require(arrowJSON["to"] as? [String: Int])
        #expect(to == ["x": 30, "y": 5])

        let rectJSON = try jsonObject(try encoder.encode(rect))
        #expect(Set(rectJSON.keys) == ["kind", "rect"])
        #expect(rectJSON["kind"] as? String == "rect")
        let rectPayload = try #require(rectJSON["rect"] as? [String: Int])
        #expect(rectPayload == ["x": 1, "y": 2, "width": 30, "height": 40])

        let highlightJSON = try jsonObject(try encoder.encode(highlight))
        #expect(Set(highlightJSON.keys) == ["kind", "points"])
        #expect(highlightJSON["kind"] as? String == "highlight")
        let points = try #require(highlightJSON["points"] as? [[String: Int]])
        #expect(points == [["x": 1, "y": 1], ["x": 5, "y": 9]])

        // Round trips, alone and as the array stored in pool.json and manifest.json.
        #expect(try decoder.decode(FragmentAnnotation.self, from: encoder.encode(arrow)) == arrow)
        #expect(try decoder.decode(FragmentAnnotation.self, from: encoder.encode(rect)) == rect)
        #expect(try decoder.decode(FragmentAnnotation.self, from: encoder.encode(highlight)) == highlight)
        #expect(
            try decoder.decode([FragmentAnnotation].self, from: encoder.encode([arrow, rect, highlight]))
                == [arrow, rect, highlight]
        )

        // Hand-written flat JSON decodes too.
        #expect(
            try decoder.decode(FragmentAnnotation.self, from: Data(#"{"kind":"highlight","points":[]}"#.utf8))
                == .highlight(points: [])
        )
        #expect(
            try decoder.decode(
                FragmentAnnotation.self,
                from: Data(#"{"kind":"arrow","from":{"x":-3,"y":0},"to":{"x":7,"y":12}}"#.utf8)
            ) == .arrow(from: PixelPoint(x: -3, y: 0), to: PixelPoint(x: 7, y: 12))
        )
        #expect(
            try decoder.decode(
                FragmentAnnotation.self,
                from: Data(#"{"kind":"rect","rect":{"x":0,"y":0,"width":0,"height":0}}"#.utf8)
            ) == .rect(PixelRect(x: 0, y: 0, width: 0, height: 0))
        )

        // Value semantics: direction is part of the arrow's identity.
        #expect(arrow != reversed)
        #expect(Set([arrow, arrow, reversed, rect, highlight]).count == 4)
    }

    // MARK: pixelated

    @Test
    func pixelatedBlendsTopLeftRegionAndLeavesRestUntouched() throws {
        let source = try makeCheckerboardImage()
        let before = try RGBAImage.read(source)
        // Fixture sanity: row 0 is the top row, so the checkerboard sits in the top-left corner.
        #expect(before[0, 0] == .red)
        #expect(before[1, 0] == .blue)
        #expect(before[0, 1] == .blue)
        #expect(before[31, 31] == .red)
        #expect(before[30, 31] == .blue)
        #expect(before[32, 0] == .green)
        #expect(before[0, 32] == .green)
        #expect(before[63, 63] == .green)

        let pixelated = try #require(
            ImageRendering.pixelated(
                source,
                rects: [PixelRect(x: 0, y: 0, width: 32, height: 32)],
                blockSize: 16
            )
        )
        #expect(pixelated.width == 64)
        #expect(pixelated.height == 64)
        let after = try RGBAImage.read(pixelated)

        // Top-left 32×32: every pixel is now a red/blue blend, which proves both that the pixels
        // were really mutated and that the rect was read top-left (a bottom-left orientation would
        // have left this quadrant as checkerboard).
        let topLeft = PixelRect(x: 0, y: 0, width: 32, height: 32)
        #expect(after.count(in: topLeft, where: { !$0.isRedBlueBlend }) == 0)

        // The blend is uniform: all four 16×16 blocks average to the same colour.
        var minima = [255, 255, 255]
        var maxima = [0, 0, 0]
        for y in 0..<32 {
            for x in 0..<32 {
                let px = after[x, y]
                let channels = [Int(px.r), Int(px.g), Int(px.b)]
                for i in 0..<3 {
                    minima[i] = min(minima[i], channels[i])
                    maxima[i] = max(maxima[i], channels[i])
                }
            }
        }
        #expect(maxima[0] - minima[0] <= 64)
        #expect(maxima[1] - minima[1] <= 64)
        #expect(maxima[2] - minima[2] <= 64)

        // Every pixel outside the rect is still the original pure green.
        let isGreen = { (px: RGBA8) -> Bool in px.isNear(.green) }
        // bottom-left
        #expect(after.count(in: PixelRect(x: 0, y: 32, width: 32, height: 32), where: isGreen) == 1024)
        // bottom-right
        #expect(after.count(in: PixelRect(x: 32, y: 32, width: 32, height: 32), where: isGreen) == 1024)
        // top-right
        #expect(after.count(in: PixelRect(x: 32, y: 0, width: 32, height: 32), where: isGreen) == 1024)
    }

    @Test
    func pixelatedLeavesImageUnchangedForEmptyAndOutOfBoundsRects() throws {
        let source = try makeCheckerboardImage()
        let before = try RGBAImage.read(source)
        let ignored: [[PixelRect]] = [
            [],
            [PixelRect(x: 0, y: 0, width: 0, height: 0)],
            [PixelRect(x: 10, y: 10, width: 32, height: 0)],
            [PixelRect(x: 10, y: 10, width: 0, height: 32)],
            [PixelRect(x: 10, y: 10, width: -8, height: 16)],
            [PixelRect(x: 100, y: 100, width: 16, height: 16)],
            [PixelRect(x: -40, y: -40, width: 32, height: 32)],
            [PixelRect(x: 0, y: 64, width: 16, height: 16)],
            [PixelRect(x: 64, y: 0, width: 16, height: 16)],
            [PixelRect(x: 0, y: 0, width: 0, height: 0), PixelRect(x: 200, y: 200, width: 10, height: 10)],
        ]
        for rects in ignored {
            let output = try #require(ImageRendering.pixelated(source, rects: rects, blockSize: 16))
            let after = try RGBAImage.read(output)
            #expect(after.width == 64 && after.height == 64)
            let differing = zip(after.pixels, before.pixels).filter { abs(Int($0) - Int($1)) > 1 }.count
            #expect(differing == 0, "rects \(rects) must not alter any pixel")
        }
    }

    @Test
    func pixelatedHonorsBlockSize() throws {
        // Top-left 32×32 in 8-pixel columns: red | blue | green | white. A 16-pixel block therefore
        // spans exactly two of them (red+blue, then green+white); 8-pixel blocks would stay pure
        // and a 32-pixel block would mix all four.
        let source = try RGBAImage.make(width: 64, height: 64) { x, y in
            guard x < 32, y < 32 else { return .black }
            if x < 16 {
                return x < 8 ? .red : .blue
            }
            return x < 24 ? .green : .white
        }
        let output = try #require(
            ImageRendering.pixelated(source, rects: [PixelRect(x: 0, y: 0, width: 32, height: 32)], blockSize: 16)
        )
        let after = try RGBAImage.read(output)

        // Columns 0..<16: every 16×16 block blends red and blue only.
        let redBlueBlocks = PixelRect(x: 0, y: 0, width: 16, height: 32)
        #expect(after.count(in: redBlueBlocks, where: { $0.isRedBlueBlend }) == 512)
        // Columns 16..<32: every 16×16 block blends green and white only.
        let greenWhiteBlocks = PixelRect(x: 16, y: 0, width: 16, height: 32)
        let isGreenWhiteBlend = { (px: RGBA8) -> Bool in
            px.a == 255 && px.r >= 32 && px.r <= 223 && px.b >= 32 && px.b <= 223 && px.g >= 191
        }
        #expect(after.count(in: greenWhiteBlocks, where: isGreenWhiteBlend) == 512)
        // Everything outside the rect is untouched.
        #expect(after.count(in: PixelRect(x: 0, y: 32, width: 64, height: 32), where: { $0 == .black }) == 2048)
        #expect(after.count(in: PixelRect(x: 32, y: 0, width: 32, height: 32), where: { $0 == .black }) == 1024)
    }

    @Test
    func pixelatedClampsPartiallyOutOfBoundsRectToTheImage() throws {
        let source = try makeCheckerboardImage()
        // Spans x −16..<16 and y −16..<16, so only the in-image 16×16 corner may change.
        let output = try #require(
            ImageRendering.pixelated(
                source,
                rects: [PixelRect(x: -16, y: -16, width: 32, height: 32)],
                blockSize: 16
            )
        )
        let after = try RGBAImage.read(output)

        #expect(after.count(in: PixelRect(x: 0, y: 0, width: 16, height: 16), where: { $0.isRedBlueBlend }) == 256)

        // The rest of the checkerboard quadrant keeps its original pixels.
        let isCheckerboard = { (px: RGBA8) -> Bool in px == .red || px == .blue }
        #expect(after.count(in: PixelRect(x: 16, y: 0, width: 16, height: 32), where: isCheckerboard) == 512)
        #expect(after.count(in: PixelRect(x: 0, y: 16, width: 16, height: 16), where: isCheckerboard) == 256)

        // Green quadrants are untouched.
        let isGreen = { (px: RGBA8) -> Bool in px.isNear(.green) }
        #expect(after.count(in: PixelRect(x: 32, y: 0, width: 32, height: 64), where: isGreen) == 2048)
        #expect(after.count(in: PixelRect(x: 0, y: 32, width: 32, height: 32), where: isGreen) == 1024)
    }

    // MARK: cropBounds / annotatedCrop

    @Test
    func cropBoundsMatchPlainCropWithoutAnnotations() throws {
        let imageSize = PixelSize(width: 400, height: 300)
        let markRect = PixelRect(x: 100, y: 100, width: 100, height: 80)

        #expect(
            ImageRendering.cropBounds(markRect: markRect, annotations: [], padding: 10, imageSize: imageSize)
                == PixelRect(x: 90, y: 90, width: 120, height: 100)
        )
        #expect(
            ImageRendering.cropBounds(markRect: markRect, annotations: [], padding: 0, imageSize: imageSize)
                == markRect
        )
        // Padding past the frame edge clamps instead of growing outside the image.
        #expect(
            ImageRendering.cropBounds(
                markRect: PixelRect(x: 5, y: 5, width: 30, height: 20),
                annotations: [],
                padding: 20,
                imageSize: PixelSize(width: 300, height: 200)
            ) == PixelRect(x: 0, y: 0, width: 55, height: 45)
        )
        // Nothing left inside the image yields nil.
        #expect(
            ImageRendering.cropBounds(
                markRect: PixelRect(x: 500, y: 500, width: 10, height: 10),
                annotations: [],
                padding: 10,
                imageSize: imageSize
            ) == nil
        )
        #expect(
            ImageRendering.cropBounds(
                markRect: PixelRect(x: 10, y: 10, width: 0, height: 0),
                annotations: [],
                padding: 0,
                imageSize: imageSize
            ) == nil
        )

        // The rendered crop has the same dimensions as the plain crop.
        let image = try makeWhiteImage(width: 400, height: 300)
        let plain = try #require(ImageRendering.crop(image, to: markRect, padding: 10))
        let annotated = try #require(
            ImageRendering.annotatedCrop(image, markRect: markRect, annotations: [], padding: 10)
        )
        #expect(plain.width == 120)
        #expect(plain.height == 100)
        #expect(annotated.width == plain.width)
        #expect(annotated.height == plain.height)
        #expect(
            ImageRendering.annotatedCrop(
                image,
                markRect: PixelRect(x: 500, y: 500, width: 10, height: 10),
                annotations: [],
                padding: 10
            ) == nil
        )
    }

    @Test
    func cropBoundsGrowToAnnotationsAndClampToImage() {
        let imageSize = PixelSize(width: 400, height: 300)
        let markRect = PixelRect(x: 100, y: 100, width: 50, height: 40)

        // Arrow from inside the mark to a point up and to the right of it: the crop encloses both.
        let upRight = FragmentAnnotation.arrow(from: PixelPoint(x: 120, y: 120), to: PixelPoint(x: 300, y: 40))
        #expect(upRight.boundingRect == PixelRect(x: 120, y: 40, width: 180, height: 80))
        #expect(
            ImageRendering.cropBounds(markRect: markRect, annotations: [upRight], padding: 10, imageSize: imageSize)
                == PixelRect(x: 90, y: 30, width: 220, height: 120)
        )
        // Direction does not matter.
        let reversed = FragmentAnnotation.arrow(from: PixelPoint(x: 300, y: 40), to: PixelPoint(x: 120, y: 120))
        #expect(
            ImageRendering.cropBounds(markRect: markRect, annotations: [reversed], padding: 10, imageSize: imageSize)
                == PixelRect(x: 90, y: 30, width: 220, height: 120)
        )

        // Clamped to the image when padding runs past the frame edge.
        let farCorner = FragmentAnnotation.arrow(from: PixelPoint(x: 120, y: 120), to: PixelPoint(x: 380, y: 290))
        #expect(farCorner.boundingRect == PixelRect(x: 120, y: 120, width: 260, height: 170))
        #expect(
            ImageRendering.cropBounds(
                markRect: markRect,
                annotations: [farCorner],
                padding: 20,
                imageSize: imageSize
            ) == PixelRect(x: 80, y: 80, width: 320, height: 220)
        )

        // Annotation entirely outside the mark: the crop covers both.
        let detached = FragmentAnnotation.arrow(from: PixelPoint(x: 200, y: 200), to: PixelPoint(x: 250, y: 220))
        #expect(
            ImageRendering.cropBounds(
                markRect: PixelRect(x: 10, y: 10, width: 30, height: 20),
                annotations: [detached],
                padding: 0,
                imageSize: imageSize
            ) == PixelRect(x: 10, y: 10, width: 240, height: 210)
        )

        // Every annotation kind contributes.
        let rectAnnotation = FragmentAnnotation.rect(PixelRect(x: 200, y: 150, width: 30, height: 30))
        let highlight = FragmentAnnotation.highlight(points: [
            PixelPoint(x: 60, y: 130),
            PixelPoint(x: 90, y: 130),
            PixelPoint(x: 90, y: 160),
        ])
        #expect(highlight.boundingRect == PixelRect(x: 60, y: 130, width: 30, height: 30))
        #expect(
            ImageRendering.cropBounds(
                markRect: markRect,
                annotations: [rectAnnotation, highlight, upRight],
                padding: 10,
                imageSize: imageSize
            ) == PixelRect(x: 50, y: 30, width: 260, height: 160)
        )

        // Annotations without a bounding rect do not contribute.
        let noExtent: [FragmentAnnotation] = [
            .rect(PixelRect(x: 0, y: 0, width: 0, height: 0)),
            .rect(PixelRect(x: 300, y: 300, width: 10, height: 0)),
            .highlight(points: []),
        ]
        #expect(noExtent.allSatisfy({ $0.boundingRect == nil }))
        #expect(
            ImageRendering.cropBounds(markRect: markRect, annotations: noExtent, padding: 10, imageSize: imageSize)
                == PixelRect(x: 90, y: 90, width: 70, height: 60)
        )
    }

    @Test
    func annotatedCropDrawsArrowRectAndHighlightInTopLeftCoordinates() throws {
        let image = try makeWhiteImage(width: 400, height: 300)
        let markRect = PixelRect(x: 100, y: 100, width: 100, height: 80)
        let padding = 10
        let annotations: [FragmentAnnotation] = [
            // Lies near the top edge of the mark: crop coordinates (16, 15) → (44, 15).
            .arrow(from: PixelPoint(x: 106, y: 105), to: PixelPoint(x: 134, y: 105)),
            .rect(PixelRect(x: 120, y: 120, width: 40, height: 30)),
            .highlight(points: [
                PixelPoint(x: 150, y: 150),
                PixelPoint(x: 170, y: 150),
                PixelPoint(x: 170, y: 170),
                PixelPoint(x: 150, y: 170),
            ]),
        ]
        let bounds = try #require(
            ImageRendering.cropBounds(
                markRect: markRect,
                annotations: annotations,
                padding: padding,
                imageSize: PixelSize(width: 400, height: 300)
            )
        )
        #expect(bounds == PixelRect(x: 90, y: 90, width: 120, height: 100))

        let crop = try #require(
            ImageRendering.annotatedCrop(image, markRect: markRect, annotations: annotations, padding: padding)
        )
        #expect(crop.width == 120)
        #expect(crop.height == 100)
        let pixels = try RGBAImage.read(crop)

        // Arrow: ink along its length near the top edge …
        #expect(hasInk(pixels, atX: 20, y: 15))
        #expect(hasInk(pixels, atX: 30, y: 15))
        #expect(hasInk(pixels, atX: 40, y: 15))
        // … and none at the vertically mirrored position, which a bottom-left origin would produce.
        #expect(isBlank(pixels, atX: 22, y: 85))
        #expect(isBlank(pixels, atX: 30, y: 85))
        #expect(isBlank(pixels, atX: 38, y: 85))
        #expect(isBlank(pixels, atX: 30, y: 84))
        #expect(isBlank(pixels, atX: 30, y: 86))

        // Rect outline (may be dashed): verify ink along each of its four edges.
        let isInked = { (px: RGBA8) -> Bool in !px.isNear(.white, tolerance: 25) }
        #expect(pixels.count(in: PixelRect(x: 34, y: 28, width: 32, height: 5), where: isInked) >= 10)
        #expect(pixels.count(in: PixelRect(x: 28, y: 34, width: 5, height: 22), where: isInked) >= 8)
        #expect(pixels.count(in: PixelRect(x: 67, y: 34, width: 5, height: 22), where: isInked) >= 8)
        #expect(pixels.count(in: PixelRect(x: 34, y: 57, width: 32, height: 5), where: isInked) >= 10)

        // Highlight: midpoints of the segments between consecutive points.
        #expect(hasInk(pixels, atX: 70, y: 60))
        #expect(hasInk(pixels, atX: 80, y: 70))

        // Interior background stays clean away from the strokes.
        #expect(isBlank(pixels, atX: 100, y: 45))
        #expect(isBlank(pixels, atX: 45, y: 80))
    }

    @Test
    func annotatedCropHonorsMaxLongSide() throws {
        let image = try makeWhiteImage(width: 3000, height: 2000)
        let markRect = PixelRect(x: 100, y: 100, width: 2780, height: 1780)
        // Bounds (90, 90, 2800, 1800): the default 2560 limit downscales, never upscales.
        let limited = try #require(
            ImageRendering.annotatedCrop(image, markRect: markRect, annotations: [], padding: 10)
        )
        #expect(limited.width == 2560)
        #expect(abs(limited.height - 1646) <= 1)

        let unscaled = try #require(
            ImageRendering.annotatedCrop(image, markRect: markRect, annotations: [], padding: 10, maxLongSide: 4000)
        )
        #expect(unscaled.width == 2800)
        #expect(unscaled.height == 1800)

        // An annotation reaching the far corner widens the bounds before the limit is applied.
        let toCorner = FragmentAnnotation.arrow(from: PixelPoint(x: 110, y: 110), to: PixelPoint(x: 2990, y: 1990))
        #expect(
            ImageRendering.cropBounds(
                markRect: markRect,
                annotations: [toCorner],
                padding: 10,
                imageSize: PixelSize(width: 3000, height: 2000)
            ) == PixelRect(x: 90, y: 90, width: 2910, height: 1910)
        )
        let wide = try #require(
            ImageRendering.annotatedCrop(
                image,
                markRect: markRect,
                annotations: [toCorner],
                padding: 10,
                maxLongSide: 1000
            )
        )
        #expect(wide.width == 1000)
        #expect(abs(wide.height - 656) <= 1)

        // A portrait crop limits its height instead.
        let portrait = try #require(
            ImageRendering.annotatedCrop(
                image,
                markRect: PixelRect(x: 1400, y: 100, width: 200, height: 1780),
                annotations: [],
                padding: 10,
                maxLongSide: 1000
            )
        )
        #expect(portrait.height == 1000)
        #expect(abs(portrait.width - 122) <= 1)
    }

    // MARK: annotatedOverview

    @Test
    func annotatedOverviewDrawsAnnotationsUnderIntactBoxAndBadge() throws {
        let image = try makeWhiteImage(width: 400, height: 300)
        let markRect = PixelRect(x: 100, y: 100, width: 100, height: 80)
        let marks = [
            OverviewMark(
                number: 1,
                rect: markRect,
                annotations: [
                    .arrow(from: PixelPoint(x: 110, y: 110), to: PixelPoint(x: 190, y: 110)),
                    .rect(PixelRect(x: 120, y: 120, width: 40, height: 30)),
                    .highlight(points: [
                        PixelPoint(x: 150, y: 150),
                        PixelPoint(x: 170, y: 150),
                        PixelPoint(x: 170, y: 170),
                        PixelPoint(x: 150, y: 170),
                    ]),
                ]
            ),
            // Runs through the vertical middle of mark 2's pill badge, which sits on the box's
            // top-left corner and extends upward (frame y 183..<200).
            OverviewMark(
                number: 2,
                rect: PixelRect(x: 50, y: 200, width: 80, height: 60),
                annotations: [.arrow(from: PixelPoint(x: 30, y: 191), to: PixelPoint(x: 160, y: 191))]
            ),
        ]
        // The two-argument initializer still yields a mark without annotations.
        #expect(OverviewMark(number: 1, rect: markRect).annotations == [])

        let overview = try #require(ImageRendering.annotatedOverview(image, marks: marks))
        #expect(overview.width == 400)
        #expect(overview.height == 300)
        let pixels = try RGBAImage.read(overview)

        // Mark 1 annotations are drawn in frame (top-left) coordinates.
        #expect(hasInk(pixels, atX: 130, y: 110))
        #expect(hasInk(pixels, atX: 150, y: 110))
        #expect(hasInk(pixels, atX: 170, y: 110))
        // rect annotation (may be dashed): verify ink along each of its four edges
        let isInked = { (px: RGBA8) -> Bool in !px.isNear(.white, tolerance: 25) }
        #expect(pixels.count(in: PixelRect(x: 124, y: 118, width: 32, height: 5), where: isInked) >= 10)
        #expect(pixels.count(in: PixelRect(x: 118, y: 124, width: 5, height: 22), where: isInked) >= 8)
        #expect(pixels.count(in: PixelRect(x: 157, y: 124, width: 5, height: 22), where: isInked) >= 8)
        #expect(pixels.count(in: PixelRect(x: 124, y: 147, width: 32, height: 5), where: isInked) >= 10)
        // highlight: midpoints of two consecutive segments
        #expect(hasInk(pixels, atX: 160, y: 150))
        #expect(hasInk(pixels, atX: 170, y: 160))
        // Background between the strokes is untouched.
        #expect(isBlank(pixels, atX: 120, y: 160))
        #expect(isBlank(pixels, atX: 180, y: 165))

        // Mark 1 box: the numbered blue box is intact on its top and left edges …
        let isBadgeBlue = { (px: RGBA8) -> Bool in px.isBadgeBlue }
        #expect(pixels.count(in: PixelRect(x: 110, y: 100, width: 80, height: 3), where: isBadgeBlue) >= 200)
        #expect(pixels.count(in: PixelRect(x: 100, y: 130, width: 3, height: 40), where: isBadgeBlue) >= 90)
        // … and so is its pill badge above the box's top-left corner, white number included.
        let badge1 = PixelRect(x: 98, y: 83, width: 27, height: 17)
        #expect(pixels.count(in: badge1, where: isBadgeBlue) >= 100)
        let isWhite = { (px: RGBA8) -> Bool in px.isNear(.white) }
        #expect(pixels.count(in: badge1, where: isWhite) >= 5)

        // Mark 2: the arrow is inked on both sides of the badge …
        #expect(hasInk(pixels, atX: 40, y: 191))
        #expect(hasInk(pixels, atX: 80, y: 191))
        #expect(hasInk(pixels, atX: 120, y: 191))
        // … but the badge covers it: the pill's left part, left of the glyph, is pure badge blue.
        // (Only meaningful while annotation strokes are not drawn in the badge colour themselves.)
        for x in 51...55 {
            #expect(pixels[x, 191].isBadgeBlue, "badge pixel (\(x), 191) must be drawn over the arrow")
        }
        #expect(pixels.count(in: PixelRect(x: 48, y: 183, width: 27, height: 17), where: isBadgeBlue) >= 100)
        #expect(pixels.count(in: PixelRect(x: 60, y: 200, width: 60, height: 3), where: isBadgeBlue) >= 150)
        // The arrow stays outside mark 2's box.
        #expect(isBlank(pixels, atX: 90, y: 230))
    }

    @Test
    func annotatedOverviewScalesAnnotationsWithTheImage() throws {
        let image = try makeWhiteImage(width: 2000, height: 1000)
        let marks = [
            OverviewMark(
                number: 1,
                rect: PixelRect(x: 400, y: 200, width: 400, height: 200),
                annotations: [.arrow(from: PixelPoint(x: 420, y: 220), to: PixelPoint(x: 780, y: 220))]
            ),
        ]
        let overview = try #require(ImageRendering.annotatedOverview(image, marks: marks, maxLongSide: 1000))
        #expect(overview.width == 1000)
        #expect(overview.height == 500)
        let pixels = try RGBAImage.read(overview)

        // Everything lands at half size: arrow midpoint (600, 220) → (300, 110), box top edge at y = 100.
        #expect(hasInk(pixels, atX: 300, y: 110))
        // Neither the box-local (y = 190) nor the image-wide (y = 390) mirror of the arrow is inked.
        #expect(isBlank(pixels, atX: 300, y: 190))
        #expect(isBlank(pixels, atX: 300, y: 390))
        let isBadgeBlue = { (px: RGBA8) -> Bool in px.isBadgeBlue }
        #expect(pixels.count(in: PixelRect(x: 210, y: 100, width: 180, height: 3), where: isBadgeBlue) >= 100)
    }
}
