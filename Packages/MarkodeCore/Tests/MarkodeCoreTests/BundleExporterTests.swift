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
                "3 images attached. What each shows, windows, positions, text in the marked area and all image paths: `\(annotationsURL.path)`"
            )
        )
        #expect(!exported.promptText.contains("Submit"))

        let annotationsOnDisk = try String(contentsOf: annotationsURL, encoding: .utf8)
        #expect(annotationsOnDisk.contains("Text in the marked area: Submit"))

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
                "8 images attached. What each shows, windows, positions, text in the marked area and all image paths: `\(annotationsURL.path)`"
            )
        )
    }

    private func readManifest(at url: URL) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func decodeAnnotations(_ value: Any?) throws -> [FragmentAnnotation]? {
        guard let value else { return nil }
        let data = try JSONSerialization.data(withJSONObject: value)
        return try JSONDecoder().decode([FragmentAnnotation].self, from: data)
    }

    @Test
    func exportWritesRawCropAndAnnotationsForAnnotatedFragment() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-export-annotated-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let frameImage = try makeSolidImage(width: 400, height: 300)
        let framePNG = try #require(ImageRendering.pngData(frameImage))
        let frameColor = try RGBAImage.read(frameImage)[0, 0]

        let session = CaptureSession(
            frontmostApp: AppContext(name: "DemoApp", bundleID: "dev.tivano.Demo"),
            frameSize: PixelSize(width: 400, height: 300),
            scale: 2.0,
            windows: []
        )
        try await store.addSession(session, framePNG: framePNG)

        let rect = PixelRect(x: 100, y: 100, width: 80, height: 60)
        let annotations: [FragmentAnnotation] = [
            // Runs through the centre of the mark.
            .arrow(from: PixelPoint(x: 110, y: 130), to: PixelPoint(x: 170, y: 130)),
            .rect(PixelRect(x: 120, y: 110, width: 20, height: 10)),
            .highlight(points: [PixelPoint(x: 150, y: 140), PixelPoint(x: 165, y: 140), PixelPoint(x: 165, y: 155)]),
        ]
        let crop = try #require(ImageRendering.crop(frameImage, to: rect, padding: 10))
        let cropPNG = try #require(ImageRendering.pngData(crop))
        let fragment = try await store.addFragment(
            sessionID: session.id,
            rect: rect,
            note: "Misaligned label",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: cropPNG,
            annotations: annotations
        )
        #expect(fragment.annotations == annotations)

        let plan = DeliveryPlan.make(fragments: [fragment], sessions: [session], attachmentBudget: 8)
        let exported = try await BundleExporter.export(
            plan,
            store: store,
            language: .en,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let fm = FileManager.default
        let cropURL = exported.directory.appendingPathComponent("crop-1.png")
        let rawCropURL = exported.directory.appendingPathComponent("crop-1.raw.png")
        #expect(fm.fileExists(atPath: cropURL.path))
        #expect(fm.fileExists(atPath: rawCropURL.path))
        #expect(ImageRendering.loadImage(at: cropURL) != nil)
        let rawCrop = try #require(ImageRendering.loadImage(at: rawCropURL))
        #expect(rawCrop.width > 0 && rawCrop.width <= 400)
        #expect(rawCrop.height > 0 && rawCrop.height <= 300)

        // The raw crop is the unannotated frame: the arrow runs through the mark's centre, so a
        // render with annotations burned in would leave ink there and in the corner strips.
        let rawPixels = try RGBAImage.read(rawCrop)
        let centerX = rawCrop.width / 2
        let centerY = rawCrop.height / 2
        let isFrameColor = { (px: RGBA8) -> Bool in px.isNear(frameColor) }
        let centre = PixelRect(x: centerX - 2, y: centerY - 2, width: 5, height: 5)
        #expect(rawPixels.count(in: centre, where: isFrameColor) == 25)
        #expect(rawPixels[0, 0].isNear(frameColor))
        #expect(rawPixels[rawCrop.width - 1, rawCrop.height - 1].isNear(frameColor))

        // manifest.json: rawCrop and annotations are additive; schema and image lists are unchanged.
        let manifest = try readManifest(at: exported.manifestURL)
        #expect(manifest["schema"] as? String == "markode.bundle/1")
        let manifestItems = try #require(manifest["items"] as? [[String: Any]])
        #expect(manifestItems.count == 1)
        let item = try #require(manifestItems.first)
        #expect(item["number"] as? Int == 1)
        #expect(item["crop"] as? String == "crop-1.png")
        #expect(item["rawCrop"] as? String == "crop-1.raw.png")
        #expect(try decodeAnnotations(item["annotations"]) == annotations)

        let manifestImages = try #require(manifest["images"] as? [[String: Any]])
        #expect(manifestImages.map { $0["file"] as? String } == ["overview-1.png", "crop-1.png"])
        #expect(exported.attachmentURLs.map(\.lastPathComponent) == ["overview-1.png", "crop-1.png"])
        #expect(exported.imageURLs.map(\.lastPathComponent) == ["overview-1.png", "crop-1.png"])
        #expect(!exported.attachmentURLs.contains(rawCropURL))
        #expect(!exported.imageURLs.contains(rawCropURL))
    }

    @Test
    func exportOmitsRawCropAndAnnotationsForPlainFragment() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-export-plain-\(UUID().uuidString)", isDirectory: true)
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
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let rect = PixelRect(x: 60, y: 40, width: 80, height: 60)
        let crop = try #require(ImageRendering.crop(frameImage, to: rect, padding: 10))
        let cropPNG = try #require(ImageRendering.pngData(crop))
        // No annotations argument at all.
        let plain = try await store.addFragment(
            sessionID: session.id, rect: rect, note: "Plain", window: nil, region: .topLeft, nearbyText: [],
            cropPNG: cropPNG, createdAt: t0
        )
        #expect(plain.annotations == nil)
        // An explicitly empty list is not "non-empty" either.
        let explicitEmpty = try await store.addFragment(
            sessionID: session.id, rect: rect, note: "Explicitly empty", window: nil, region: .bottomRight, nearbyText: [],
            cropPNG: cropPNG, annotations: [], createdAt: t0.addingTimeInterval(10)
        )

        let plan = DeliveryPlan.make(
            fragments: [plain, explicitEmpty],
            sessions: [session],
            attachmentBudget: 8
        )
        let exported = try await BundleExporter.export(plan, store: store, language: .en, now: t0.addingTimeInterval(100))

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: exported.directory.appendingPathComponent("crop-1.png").path))
        #expect(fm.fileExists(atPath: exported.directory.appendingPathComponent("crop-2.png").path))
        #expect(!fm.fileExists(atPath: exported.directory.appendingPathComponent("crop-1.raw.png").path))
        #expect(!fm.fileExists(atPath: exported.directory.appendingPathComponent("crop-2.raw.png").path))

        let manifest = try readManifest(at: exported.manifestURL)
        #expect(manifest["schema"] as? String == "markode.bundle/1")
        let manifestItems = try #require(manifest["items"] as? [[String: Any]])
        #expect(manifestItems.count == 2)
        let item1 = try #require(manifestItems.first { $0["number"] as? Int == 1 })
        let item2 = try #require(manifestItems.first { $0["number"] as? Int == 2 })
        // nil annotations: both keys are omitted.
        #expect(!item1.keys.contains("rawCrop"))
        #expect(!item1.keys.contains("annotations"))
        // [] annotations: no raw crop is written; the list itself may be echoed.
        #expect(!item2.keys.contains("rawCrop"))

        let manifestImages = try #require(manifest["images"] as? [[String: Any]])
        #expect(manifestImages.map { $0["file"] as? String } == ["overview-1.png", "crop-1.png", "crop-2.png"])
        #expect(exported.attachmentURLs.map(\.lastPathComponent) == ["overview-1.png", "crop-1.png", "crop-2.png"])
        #expect(exported.imageURLs.map(\.lastPathComponent) == ["overview-1.png", "crop-1.png", "crop-2.png"])
    }

    private func posixMode(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        return permissions.intValue & 0o777
    }

    @Test
    func exportAppliesRestrictivePermissionsToFoldersAndFiles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-export-perms-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)
        // Loosen bundles/ beforehand to verify BundleExporter tightens existing folders to 0700.
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.bundlesDirectory.path)

        let frameImage = try makeSolidImage(width: 400, height: 300)
        let framePNG = try #require(ImageRendering.pngData(frameImage))
        let session = CaptureSession(
            frontmostApp: AppContext(name: "DemoApp", bundleID: "dev.tivano.Demo"),
            frameSize: PixelSize(width: 400, height: 300),
            scale: 2.0,
            windows: []
        )
        let rect = PixelRect(x: 40, y: 40, width: 80, height: 60)
        let crop = try #require(ImageRendering.crop(frameImage, to: rect, padding: 10))
        let cropPNG = try #require(ImageRendering.pngData(crop))
        let fragment = try await store.addFragment(
            in: session,
            framePNG: framePNG,
            rect: rect,
            note: "Annotated",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: cropPNG,
            annotations: [.arrow(from: PixelPoint(x: 50, y: 50), to: PixelPoint(x: 110, y: 90))]
        )
        // Loosen stored crop.png to verify the bundle copy still gets 0600.
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.cropURL(for: fragment.id).path)

        let plan = DeliveryPlan.make(fragments: [fragment], sessions: [session], attachmentBudget: 8)
        let exported = try await BundleExporter.export(
            plan,
            store: store,
            language: .en,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )

        #expect(try posixMode(of: store.bundlesDirectory) == 0o700)
        #expect(try posixMode(of: exported.directory) == 0o700)

        let expectedFiles = [
            "overview-1.png",
            "crop-1.png",
            "crop-1.raw.png",
            "annotations.md",
            "prompt.md",
            "manifest.json",
        ]
        for fileName in expectedFiles {
            let url = exported.directory.appendingPathComponent(fileName, isDirectory: false)
            #expect(fm.fileExists(atPath: url.path))
            #expect(try posixMode(of: url) == 0o600)
        }
    }

    @Test
    func exportMultipleSessionsWithAnnotatedItemsProducesAllOverviewsAndRawCrops() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-export-multi-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let frame1 = try makeSolidImage(width: 300, height: 200)
        let frame2 = try makeSolidImage(width: 400, height: 300)
        let frame1PNG = try #require(ImageRendering.pngData(frame1))
        let frame2PNG = try #require(ImageRendering.pngData(frame2))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let s1 = CaptureSession(
            createdAt: t0,
            frontmostApp: AppContext(name: "AppOne", bundleID: "dev.tivano.One"),
            frameSize: PixelSize(width: 300, height: 200),
            scale: 1.0,
            windows: []
        )
        let s2 = CaptureSession(
            createdAt: t0.addingTimeInterval(10),
            frontmostApp: AppContext(name: "AppTwo", bundleID: "dev.tivano.Two"),
            frameSize: PixelSize(width: 400, height: 300),
            scale: 2.0,
            windows: []
        )

        let r1 = PixelRect(x: 20, y: 20, width: 60, height: 40)
        let r2 = PixelRect(x: 80, y: 80, width: 80, height: 60)
        let crop1 = try #require(ImageRendering.crop(frame1, to: r1, padding: 8))
        let c1PNG = try #require(ImageRendering.pngData(crop1))
        let crop2 = try #require(ImageRendering.crop(frame2, to: r2, padding: 8))
        let c2PNG = try #require(ImageRendering.pngData(crop2))

        let f1 = try await store.addFragment(
            in: s1,
            framePNG: frame1PNG,
            rect: r1,
            note: "First session",
            window: nil,
            region: .topLeft,
            nearbyText: [],
            cropPNG: c1PNG,
            annotations: [.rect(PixelRect(x: 24, y: 24, width: 20, height: 12))],
            createdAt: t0.addingTimeInterval(1)
        )
        let f2 = try await store.addFragment(
            in: s2,
            framePNG: frame2PNG,
            rect: r2,
            note: "Second session",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: c2PNG,
            annotations: [.arrow(from: PixelPoint(x: 90, y: 90), to: PixelPoint(x: 150, y: 120))],
            createdAt: t0.addingTimeInterval(11)
        )

        let plan = DeliveryPlan.make(fragments: [f1, f2], sessions: [s1, s2], attachmentBudget: 8)
        let exported = try await BundleExporter.export(plan, store: store, language: .en, now: t0.addingTimeInterval(60))

        let fm = FileManager.default
        for name in ["overview-1.png", "overview-2.png", "crop-1.png", "crop-1.raw.png", "crop-2.png", "crop-2.raw.png"] {
            #expect(fm.fileExists(atPath: exported.directory.appendingPathComponent(name).path))
        }

        // Deleting a fragment removes the exported bundle whose manifest references it.
        try await store.delete([f1.id])
        #expect(!fm.fileExists(atPath: exported.directory.path))
    }
}
