import CoreGraphics
import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct BundleExporterTests {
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
    func exportBundleAndMissingFrameError() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let frameImage = try makeSolidImage(width: 400, height: 300)
        let framePNG = try #require(ImageRendering.pngData(frameImage))

        let session = CaptureSession(
            frontmostApp: AppContext(name: "DemoApp", bundleID: "dev.tivano.Demo"),
            frameSize: PixelSize(width: 400, height: 300),
            scale: 2.0,
            windows: []
        )
        try await store.addSession(session, framePNG: framePNG)

        let r1 = PixelRect(x: 20, y: 30, width: 80, height: 60)
        let crop1 = try #require(ImageRendering.crop(frameImage, to: r1, padding: 10))
        let crop1PNG = try #require(ImageRendering.pngData(crop1))
        let f1 = try await store.addFragment(
            sessionID: session.id,
            rect: r1,
            note: "Check button contrast",
            window: nil,
            region: .topLeft,
            nearbyText: ["Submit"],
            cropPNG: crop1PNG
        )

        let r2 = PixelRect(x: 200, y: 150, width: 100, height: 80)
        let crop2 = try #require(ImageRendering.crop(frameImage, to: r2, padding: 10))
        let crop2PNG = try #require(ImageRendering.pngData(crop2))
        let f2 = try await store.addFragment(
            sessionID: session.id,
            rect: r2,
            note: "Spacing too tight",
            window: nil,
            region: .bottomRight,
            nearbyText: [],
            cropPNG: crop2PNG
        )

        let plan = DeliveryPlan.make(
            fragments: [f1, f2],
            sessions: [session],
            attachmentBudget: 8
        )
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let exported = try await BundleExporter.export(
            plan,
            store: store,
            language: .en,
            now: now
        )

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: exported.directory.path))

        let overview1URL = exported.directory.appendingPathComponent("overview-1.png")
        let crop1URL = exported.directory.appendingPathComponent("crop-1.png")
        let crop2URL = exported.directory.appendingPathComponent("crop-2.png")
        let annotationsURL = exported.directory.appendingPathComponent("annotations.md")
        let promptURL = exported.directory.appendingPathComponent("prompt.md")
        let manifestURL = exported.directory.appendingPathComponent("manifest.json")

        for url in [overview1URL, crop1URL, crop2URL, annotationsURL, promptURL, manifestURL] {
            #expect(fm.fileExists(atPath: url.path))
        }

        #expect(exported.detailsURL == annotationsURL)
        #expect(exported.attachmentURLs == [overview1URL, crop1URL, crop2URL])
        let promptOnDisk = try String(contentsOf: promptURL, encoding: .utf8)
        #expect(promptOnDisk == exported.promptText)
        #expect(
            exported.promptText.hasSuffix(
                "3 images attached. What each shows, windows, positions, nearby text and all image paths: `\(annotationsURL.path)`"
            )
        )
        #expect(!exported.promptText.contains("Submit"))

        let annotationsOnDisk = try String(contentsOf: annotationsURL, encoding: .utf8)
        #expect(annotationsOnDisk.contains("Nearby text: Submit"))

        let manifestData = try Data(contentsOf: manifestURL)
        let manifestJSON = try #require(
            try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
        )
        #expect(manifestJSON["schema"] as? String == "markode.bundle/1")
        let manifestItems = try #require(manifestJSON["items"] as? [[String: Any]])
        #expect(manifestItems.count == 2)

        // Deleting frame file causes .missingFrame
        try fm.removeItem(at: store.frameURL(for: session.id))
        await #expect(throws: BundleExporterError.missingFrame(session.id)) {
            _ = try await BundleExporter.export(plan, store: store, language: .en, now: now)
        }
    }

    @Test
    func imageRenderingDownscaleNoUpscaleAndCropClamp() throws {
        let wide = try makeSolidImage(width: 4000, height: 1000)
        let marks = [
            OverviewMark(number: 1, rect: PixelRect(x: 40, y: 10, width: 300, height: 200)),
            OverviewMark(number: 2, rect: PixelRect(x: 1000, y: 400, width: 500, height: 300)),
        ]
        let downscaled = try #require(
            ImageRendering.annotatedOverview(wide, marks: marks, maxLongSide: 2000)
        )
        #expect(downscaled.width == 2000)
        #expect(downscaled.height == 500)

        let small = try makeSolidImage(width: 300, height: 200)
        let unscaled = try #require(ImageRendering.annotatedOverview(small, marks: []))
        #expect(unscaled.width == 300)
        #expect(unscaled.height == 200)

        // Crop near top-left edge clamps properly
        let edgeCrop = try #require(
            ImageRendering.crop(small, to: PixelRect(x: 5, y: 5, width: 30, height: 20), padding: 20)
        )
        #expect(edgeCrop.width == 55)
        #expect(edgeCrop.height == 45)
    }

    @Test
    func exportContactSheetWhenOverAttachmentBudget() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-export-sheet-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let frameImage = try makeSolidImage(width: 400, height: 300)
        let framePNG = try #require(ImageRendering.pngData(frameImage))

        let session = CaptureSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frontmostApp: AppContext(name: "DemoApp", bundleID: "dev.tivano.Demo"),
            frameSize: PixelSize(width: 400, height: 300),
            scale: 2.0,
            windows: []
        )
        try await store.addSession(session, framePNG: framePNG)

        var fragments: [Fragment] = []
        for idx in 0..<8 {
            let rect = PixelRect(x: 10 + idx * 40, y: 20 + (idx % 3) * 60, width: 36, height: 32)
            let crop = try #require(ImageRendering.crop(frameImage, to: rect, padding: 8))
            let cropPNG = try #require(ImageRendering.pngData(crop))
            let fragment = try await store.addFragment(
                sessionID: session.id,
                rect: rect,
                note: "Issue \(idx + 1)",
                window: nil,
                region: .center,
                nearbyText: [],
                cropPNG: cropPNG,
                createdAt: Date(timeIntervalSince1970: 1_700_000_010 + Double(idx))
            )
            fragments.append(fragment)
        }

        let plan = DeliveryPlan.make(
            fragments: fragments,
            sessions: [session],
            attachmentBudget: 8
        )
        let exported = try await BundleExporter.export(
            plan,
            store: store,
            language: .en,
            now: Date(timeIntervalSince1970: 1_700_001_000)
        )

        #expect(exported.attachmentURLs.map(\.lastPathComponent) == [
            "overview-1.png",
            "crop-1.png",
            "crop-2.png",
            "crop-3.png",
            "crop-4.png",
            "crop-5.png",
            "crop-6.png",
            "sheet-1.png",
        ])

        let sheetURL = exported.directory.appendingPathComponent("sheet-1.png")
        #expect(ImageRendering.loadImage(at: sheetURL) != nil)

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: exported.directory.appendingPathComponent("crop-7.png").path))
        #expect(fm.fileExists(atPath: exported.directory.appendingPathComponent("crop-8.png").path))

        let manifestData = try Data(contentsOf: exported.manifestURL)
        let manifestJSON = try #require(
            try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
        )
        let manifestImages = try #require(manifestJSON["images"] as? [[String: Any]])
        let hasExpectedSheetEntry = manifestImages.contains { entry in
            entry["attached"] as? Bool == true
                && entry["file"] as? String == "sheet-1.png"
                && entry["kind"] as? String == "sheet"
                && entry["numbers"] as? [Int] == [7, 8]
        }
        #expect(hasExpectedSheetEntry)

        let manifestItems = try #require(manifestJSON["items"] as? [[String: Any]])
        let item1 = try #require(manifestItems.first { $0["number"] as? Int == 1 })
        let item7 = try #require(manifestItems.first { $0["number"] as? Int == 7 })
        let item8 = try #require(manifestItems.first { $0["number"] as? Int == 8 })
        #expect(!item1.keys.contains("sheet"))
        #expect(item7["sheet"] as? String == "sheet-1.png")
        #expect(item8["sheet"] as? String == "sheet-1.png")

        let annotationsURL = exported.directory.appendingPathComponent("annotations.md")
        let promptURL = exported.directory.appendingPathComponent("prompt.md")
        #expect(exported.detailsURL == annotationsURL)
        #expect(fm.fileExists(atPath: annotationsURL.path))
        let annotationsOnDisk = try String(contentsOf: annotationsURL, encoding: .utf8)
        #expect(annotationsOnDisk.contains("Close-ups of #7–#8 on one sheet"))

        let promptOnDisk = try String(contentsOf: promptURL, encoding: .utf8)
        #expect(exported.promptText == promptOnDisk)
        #expect(
            exported.promptText.hasSuffix(
                "8 images attached. What each shows, windows, positions, nearby text and all image paths: `\(annotationsURL.path)`"
            )
        )
    }
}
