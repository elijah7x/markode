#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(
        Data("Usage: swift scripts/generate_icon.swift <appiconset-dir>\n".utf8)
    )
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func makeContext(size: Int) -> CGContext {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil,
              width: size,
              height: size,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else {
        fatalError("Failed to create \(size)x\(size) CGContext")
    }
    return context
}

func hexColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func makeLinearGradient(
    colorSpace: CGColorSpace,
    startColor: CGColor,
    endColor: CGColor
) -> CGGradient {
    guard let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [startColor, endColor] as CFArray,
        locations: [0.0, 1.0]
    ) else {
        fatalError("Failed to create CGGradient")
    }
    return gradient
}

func fillGradient(
    in ctx: CGContext,
    path: CGPath,
    colorSpace: CGColorSpace,
    startColor: CGColor,
    endColor: CGColor,
    start: CGPoint,
    end: CGPoint
) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(
        makeLinearGradient(colorSpace: colorSpace, startColor: startColor, endColor: endColor),
        start: start,
        end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
}

func strokeGradient(
    in ctx: CGContext,
    path: CGPath,
    lineWidth: CGFloat,
    colorSpace: CGColorSpace,
    startColor: CGColor,
    endColor: CGColor,
    start: CGPoint,
    end: CGPoint
) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(lineWidth)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        makeLinearGradient(colorSpace: colorSpace, startColor: startColor, endColor: endColor),
        start: start,
        end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
}

func makeSquirclePath() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 180, y: 44))
    path.addLine(to: CGPoint(x: 332, y: 44))
    path.addCurve(
        to: CGPoint(x: 438.5, y: 73.5),
        control1: CGPoint(x: 388, y: 44),
        control2: CGPoint(x: 416, y: 51)
    )
    path.addCurve(
        to: CGPoint(x: 468, y: 180),
        control1: CGPoint(x: 461, y: 96),
        control2: CGPoint(x: 468, y: 124)
    )
    path.addLine(to: CGPoint(x: 468, y: 332))
    path.addCurve(
        to: CGPoint(x: 438.5, y: 438.5),
        control1: CGPoint(x: 468, y: 388),
        control2: CGPoint(x: 461, y: 416)
    )
    path.addCurve(
        to: CGPoint(x: 332, y: 468),
        control1: CGPoint(x: 416, y: 461),
        control2: CGPoint(x: 388, y: 468)
    )
    path.addLine(to: CGPoint(x: 180, y: 468))
    path.addCurve(
        to: CGPoint(x: 73.5, y: 438.5),
        control1: CGPoint(x: 124, y: 468),
        control2: CGPoint(x: 96, y: 461)
    )
    path.addCurve(
        to: CGPoint(x: 44, y: 332),
        control1: CGPoint(x: 51, y: 416),
        control2: CGPoint(x: 44, y: 388)
    )
    path.addLine(to: CGPoint(x: 44, y: 180))
    path.addCurve(
        to: CGPoint(x: 73.5, y: 73.5),
        control1: CGPoint(x: 44, y: 124),
        control2: CGPoint(x: 51, y: 96)
    )
    path.addCurve(
        to: CGPoint(x: 180, y: 44),
        control1: CGPoint(x: 96, y: 51),
        control2: CGPoint(x: 124, y: 44)
    )
    path.closeSubpath()
    return path
}

func drawMasterIcon() -> CGImage {
    let masterSize = 1024
    let ctx = makeContext(size: masterSize)
    let canvas = CGFloat(masterSize)

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
        fatalError("Failed to create sRGB color space")
    }

    ctx.clear(CGRect(x: 0, y: 0, width: canvas, height: canvas))

    // 1. Map the 512x512 top-down SVG plate [44..468] onto the macOS 824x824 icon plate [100..924].
    let scale: CGFloat = 824.0 / 424.0
    let tx: CGFloat = 100.0 - 44.0 * scale
    let ty: CGFloat = 924.0 + 44.0 * scale

    ctx.saveGState()
    ctx.translateBy(x: tx, y: ty)
    ctx.scaleBy(x: scale, y: -scale)

    let squirclePath = makeSquirclePath()

    // Outer macOS drop shadows on the unclipped canvas (base pixel space, negative y is downward).
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12),
        blur: 28,
        color: CGColor(srgbRed: 0.08, green: 0.12, blue: 0.20, alpha: 0.24)
    )
    ctx.setFillColor(hexColor(0xDCE5F2))
    ctx.addPath(squirclePath)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -3),
        blur: 7,
        color: CGColor(srgbRed: 0.08, green: 0.12, blue: 0.20, alpha: 0.12)
    )
    ctx.setFillColor(hexColor(0xDCE5F2))
    ctx.addPath(squirclePath)
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped interior artwork (512x512 top-down user space).
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Background linear gradient
    ctx.drawLinearGradient(
        makeLinearGradient(
            colorSpace: colorSpace,
            startColor: hexColor(0xEFF4FA),
            endColor: hexColor(0xDCE5F2)
        ),
        start: CGPoint(x: 84, y: 44),
        end: CGPoint(x: 428, y: 468),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Swallow & Note Card group with a single unified diffused shadow.
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12.0 * scale),
        blur: 24.0 * scale,
        color: CGColor(srgbRed: 27.0 / 255.0, green: 42.0 / 255.0, blue: 64.0 / 255.0, alpha: 0.20)
    )
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    let beakGradientStart = CGPoint(x: 296, y: 192)
    let beakGradientEnd = CGPoint(x: 334, y: 210)
    let beakStartColor = hexColor(0x313D4F)
    let beakEndColor = hexColor(0x222B38)

    // a) Lower beak
    let lowerBeak = CGMutablePath()
    lowerBeak.move(to: CGPoint(x: 296, y: 204))
    lowerBeak.addLine(to: CGPoint(x: 328, y: 212))
    lowerBeak.addLine(to: CGPoint(x: 294, y: 215))
    lowerBeak.closeSubpath()
    fillGradient(
        in: ctx,
        path: lowerBeak,
        colorSpace: colorSpace,
        startColor: beakStartColor,
        endColor: beakEndColor,
        start: beakGradientStart,
        end: beakGradientEnd
    )

    // b) Rotated sage note card
    ctx.saveGState()
    ctx.translateBy(x: 318, y: 206)
    ctx.rotate(by: 10.0 * .pi / 180.0)
    ctx.translateBy(x: -318, y: -206)

    let cardPath = CGPath(
        roundedRect: CGRect(x: 314, y: 184, width: 82, height: 52),
        cornerWidth: 10,
        cornerHeight: 10,
        transform: nil
    )
    fillGradient(
        in: ctx,
        path: cardPath,
        colorSpace: colorSpace,
        startColor: hexColor(0x689D85),
        endColor: hexColor(0x52846E),
        start: CGPoint(x: 314, y: 184),
        end: CGPoint(x: 396, y: 236)
    )

    let white = hexColor(0xFFFFFF)
    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: 343.0 - 6.5, y: 210.0 - 6.5, width: 13.0, height: 13.0))

    let capsulePath = CGPath(
        roundedRect: CGRect(x: 356, y: 204.5, width: 28, height: 11),
        cornerWidth: 5.5,
        cornerHeight: 5.5,
        transform: nil
    )
    ctx.addPath(capsulePath)
    ctx.fillPath()
    ctx.restoreGState()

    // c) Swallow body
    let bodyPath = CGMutablePath()
    bodyPath.move(to: CGPoint(x: 266, y: 166))
    bodyPath.addCurve(
        to: CGPoint(x: 304, y: 202),
        control1: CGPoint(x: 290, y: 166),
        control2: CGPoint(x: 304, y: 182)
    )
    bodyPath.addCurve(
        to: CGPoint(x: 242, y: 304),
        control1: CGPoint(x: 304, y: 240),
        control2: CGPoint(x: 282, y: 280)
    )
    bodyPath.addCurve(
        to: CGPoint(x: 138, y: 378),
        control1: CGPoint(x: 216, y: 320),
        control2: CGPoint(x: 182, y: 344)
    )
    bodyPath.addCurve(
        to: CGPoint(x: 128, y: 370),
        control1: CGPoint(x: 131, y: 383),
        control2: CGPoint(x: 124, y: 378)
    )
    bodyPath.addLine(to: CGPoint(x: 176, y: 304))
    bodyPath.addLine(to: CGPoint(x: 114, y: 332))
    bodyPath.addCurve(
        to: CGPoint(x: 106, y: 322),
        control1: CGPoint(x: 106, y: 335),
        control2: CGPoint(x: 101, y: 329)
    )
    bodyPath.addCurve(
        to: CGPoint(x: 224, y: 188),
        control1: CGPoint(x: 138, y: 286),
        control2: CGPoint(x: 178, y: 242)
    )
    bodyPath.addCurve(
        to: CGPoint(x: 266, y: 166),
        control1: CGPoint(x: 238, y: 172),
        control2: CGPoint(x: 252, y: 166)
    )
    bodyPath.closeSubpath()
    fillGradient(
        in: ctx,
        path: bodyPath,
        colorSpace: colorSpace,
        startColor: hexColor(0x222936),
        endColor: hexColor(0x171C26),
        start: CGPoint(x: 128, y: 166),
        end: CGPoint(x: 298, y: 376)
    )

    // d) Upper wing
    let wingPath = CGMutablePath()
    wingPath.move(to: CGPoint(x: 238, y: 206))
    wingPath.addCurve(
        to: CGPoint(x: 134, y: 128),
        control1: CGPoint(x: 214, y: 166),
        control2: CGPoint(x: 174, y: 138)
    )
    wingPath.addCurve(
        to: CGPoint(x: 126, y: 142),
        control1: CGPoint(x: 125, y: 126),
        control2: CGPoint(x: 121, y: 134)
    )
    wingPath.addCurve(
        to: CGPoint(x: 214, y: 268),
        control1: CGPoint(x: 148, y: 186),
        control2: CGPoint(x: 174, y: 234)
    )
    wingPath.addCurve(
        to: CGPoint(x: 246, y: 258),
        control1: CGPoint(x: 224, y: 276),
        control2: CGPoint(x: 240, y: 272)
    )
    wingPath.addCurve(
        to: CGPoint(x: 238, y: 206),
        control1: CGPoint(x: 254, y: 238),
        control2: CGPoint(x: 250, y: 220)
    )
    wingPath.closeSubpath()
    fillGradient(
        in: ctx,
        path: wingPath,
        colorSpace: colorSpace,
        startColor: hexColor(0x546882),
        endColor: hexColor(0x42536A),
        start: CGPoint(x: 130, y: 130),
        end: CGPoint(x: 246, y: 268)
    )

    // e) Snow chest
    let chestPath = CGMutablePath()
    chestPath.move(to: CGPoint(x: 289, y: 214))
    chestPath.addCurve(
        to: CGPoint(x: 232, y: 294),
        control1: CGPoint(x: 290, y: 244),
        control2: CGPoint(x: 272, y: 276)
    )
    chestPath.addCurve(
        to: CGPoint(x: 226, y: 284),
        control1: CGPoint(x: 224, y: 297),
        control2: CGPoint(x: 220, y: 291)
    )
    chestPath.addCurve(
        to: CGPoint(x: 262, y: 218),
        control1: CGPoint(x: 246, y: 264),
        control2: CGPoint(x: 258, y: 242)
    )
    chestPath.addCurve(
        to: CGPoint(x: 289, y: 214),
        control1: CGPoint(x: 264, y: 208),
        control2: CGPoint(x: 288, y: 205)
    )
    chestPath.closeSubpath()
    fillGradient(
        in: ctx,
        path: chestPath,
        colorSpace: colorSpace,
        startColor: hexColor(0xFFFFFF),
        endColor: hexColor(0xEAF1F9),
        start: CGPoint(x: 288, y: 210),
        end: CGPoint(x: 226, y: 294)
    )

    // f) Upper beak
    let upperBeak = CGMutablePath()
    upperBeak.move(to: CGPoint(x: 296, y: 190))
    upperBeak.addLine(to: CGPoint(x: 332, y: 202.5))
    upperBeak.addCurve(
        to: CGPoint(x: 331.5, y: 206.2),
        control1: CGPoint(x: 334.5, y: 203.3),
        control2: CGPoint(x: 334.2, y: 206)
    )
    upperBeak.addLine(to: CGPoint(x: 296, y: 205))
    upperBeak.closeSubpath()
    fillGradient(
        in: ctx,
        path: upperBeak,
        colorSpace: colorSpace,
        startColor: beakStartColor,
        endColor: beakEndColor,
        start: beakGradientStart,
        end: beakGradientEnd
    )

    // g) Eye
    ctx.setFillColor(hexColor(0xF8FBFF))
    ctx.fillEllipse(in: CGRect(x: 278 - 7, y: 190 - 7, width: 14, height: 14))

    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // 3. Inner squircle finishing rims (still clipped to squircle).
    strokeGradient(
        in: ctx,
        path: squirclePath,
        lineWidth: 4.5,
        colorSpace: colorSpace,
        startColor: hexColor(0xFFFFFF, alpha: 0.92),
        endColor: hexColor(0xFFFFFF, alpha: 0.0),
        start: CGPoint(x: 256, y: 44),
        end: CGPoint(x: 256, y: 212)
    )

    strokeGradient(
        in: ctx,
        path: squirclePath,
        lineWidth: 4.5,
        colorSpace: colorSpace,
        startColor: hexColor(0x283A52, alpha: 0.0),
        endColor: hexColor(0x283A52, alpha: 0.14),
        start: CGPoint(x: 256, y: 306),
        end: CGPoint(x: 256, y: 468)
    )

    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(hexColor(0x526682, alpha: 0.12))
    ctx.setLineWidth(2.5)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip
    ctx.restoreGState() // End 512-space transform

    guard let image = ctx.makeImage() else {
        fatalError("Failed to create master icon image")
    }
    return image
}

func resize(_ master: CGImage, to pixels: Int) -> CGImage {
    if master.width == pixels && master.height == pixels {
        return master
    }
    let ctx = makeContext(size: pixels)
    ctx.interpolationQuality = .high
    ctx.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    guard let scaled = ctx.makeImage() else {
        fatalError("Failed to scale icon to \(pixels)x\(pixels)")
    }
    return scaled
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        "public.png" as CFString,
        1,
        nil
    ) else {
        throw NSError(domain: "generate_icon", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not create PNG destination at \(url.path)"
        ])
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "generate_icon", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Could not finalize PNG at \(url.path)"
        ])
    }
}

let master = drawMasterIcon()

let specs: [(filename: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for spec in specs {
    let icon = resize(master, to: spec.pixels)
    let url = outputDir.appendingPathComponent(spec.filename, isDirectory: false)
    try writePNG(icon, to: url)
}
