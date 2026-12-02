import CoreGraphics
import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct ContactSheetTests {
    private func makeSolidImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.7, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    @Test
    func emptyInputReturnsNil() {
        #expect(ImageRendering.contactSheet([]) == nil)
    }

    @Test
    func fourVariedCellsDimensionsAndBackgroundPixel() throws {
        let cells: [(number: Int, image: CGImage)] = [
            (number: 1, image: try makeSolidImage(width: 200, height: 100)),
            (number: 2, image: try makeSolidImage(width: 120, height: 80)),
            (number: 3, image: try makeSolidImage(width: 200, height: 60)),
            (number: 4, image: try makeSolidImage(width: 80, height: 100)),
        ]
        let sheet = try #require(ImageRendering.contactSheet(cells))
        #expect(sheet.width == 448)
        #expect(sheet.height == 320)

        let width = sheet.width
        let height = sheet.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else {
                return false
            }
            context.draw(sheet, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drawn)

        let offset = 2 * bytesPerRow + 2 * 4
        #expect(pixels[offset] == 242)
        #expect(pixels[offset + 1] == 242)
        #expect(pixels[offset + 2] == 247)
    }

    @Test
    func threeLargeCellsDownscaleToMaxLongSide() throws {
        let cell = try makeSolidImage(width: 3000, height: 2000)
        let sheet = try #require(
            ImageRendering.contactSheet([
                (number: 1, image: cell),
                (number: 2, image: cell),
                (number: 3, image: cell),
            ])
        )
        #expect(sheet.width == 2560)
        #expect(sheet.height == 1998)
    }
}
