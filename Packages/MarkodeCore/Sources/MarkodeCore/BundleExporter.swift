import CoreGraphics
import Foundation

public struct ExportedBundle: Equatable, Sendable {
    public var directory: URL
    public var manifestURL: URL
    public var detailsURL: URL
    public var promptText: String
    /// plan.attachedImages order.
    public var attachmentURLs: [URL]
    /// plan.images order.
    public var imageURLs: [URL]
}

public enum BundleExporterError: Error, Equatable, Sendable {
    case missingFrame(UUID)
    case missingCrop(UUID)
    case renderFailed(String)
    case io(String)
}

/// Schema `"markode.bundle/1"`.
/// Migration note: keeping `"markode.bundle/1"` because adding image kind `"sheet"` and
/// the optional item keys `"sheet"`, `"rawCrop"`, and `"annotations"` is strictly additive.
/// The bundle also contains `annotations.md` (full details) and `prompt.md` (the short text
/// that was sent); the manifest schema itself is unchanged.
private struct BundleManifest: Codable, Sendable {
    var schema: String
    var createdAt: Date
    var language: PromptLanguage
    var items: [BundleManifestItem]
    var images: [BundleManifestImage]
}

private struct BundleManifestItem: Codable, Sendable {
    var number: Int
    var fragmentID: UUID
    var note: String
    var app: String
    var bundleID: String?
    var windowTitle: String?
    var region: RegionHint?
    var rect: PixelRect
    var frameSize: PixelSize
    var nearbyText: [String]
    var overview: String
    var crop: String
    var rawCrop: String?
    var sheet: String?
    var annotations: [FragmentAnnotation]?
}

private struct BundleManifestImage: Codable, Sendable {
    var file: String
    var kind: DeliveryImageKind
    var numbers: [Int]
    var attached: Bool
}

public enum BundleExporter {
    /// Runs off the caller's actor (declare it `@concurrent`).
    @concurrent
    public static func export(
        _ plan: DeliveryPlan,
        store: FragmentStore,
        language: PromptLanguage,
        now: Date = Date()
    ) async throws -> ExportedBundle {
        let fm = FileManager.default
        let bundlesRoot = store.bundlesDirectory
        do {
            try StoreFileIO.ensureDirectory(at: bundlesRoot, fileManager: fm)
        } catch {
            throw BundleExporterError.io(String(describing: error))
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let timestamp = formatter.string(from: now)

        let bundleDirectory = try makeUniqueBundleDirectory(
            under: bundlesRoot,
            timestamp: timestamp,
            fileManager: fm
        )

        do {
            var sessionIndexByID: [UUID: Int] = [:]
            var sessionByID: [UUID: CaptureSession] = [:]
            var rawCropByNumber: [Int: String] = [:]

            for (idx, session) in plan.sessions.enumerated() {
                let k = idx + 1
                sessionIndexByID[session.id] = k
                sessionByID[session.id] = session

                // Handle one session frame at a time so full frames are released before the next.
                try autoreleasepool {
                    let frameURL = store.frameURL(for: session.id)
                    guard let frameImage = ImageRendering.loadImage(at: frameURL) else {
                        throw BundleExporterError.missingFrame(session.id)
                    }

                    let sessionItems = plan.items.filter { $0.fragment.sessionID == session.id }
                    let marks = sessionItems.map {
                        OverviewMark(
                            number: $0.number,
                            rect: $0.fragment.rect,
                            annotations: $0.fragment.annotations ?? []
                        )
                    }

                    let overviewKey = "overview-\(k)"
                    guard let annotated = ImageRendering.annotatedOverview(frameImage, marks: marks),
                          let png = ImageRendering.pngData(annotated)
                    else {
                        throw BundleExporterError.renderFailed(overviewKey)
                    }

                    let overviewURL = bundleDirectory.appendingPathComponent(
                        "\(overviewKey).png",
                        isDirectory: false
                    )
                    try StoreFileIO.writeFileAtomically(
                        png,
                        to: overviewURL,
                        ensureParentDirectory: false,
                        fileManager: fm
                    )

                    let padding = Int((12.0 * session.scale).rounded())
                    for item in sessionItems {
                        guard let annotations = item.fragment.annotations, !annotations.isEmpty else {
                            continue
                        }
                        try autoreleasepool {
                            let rawKey = "crop-\(item.number).raw"
                            let rawFileName = "\(rawKey).png"
                            guard let rawImage = ImageRendering.crop(
                                frameImage,
                                to: item.fragment.rect,
                                padding: padding
                            ),
                                let rawPNG = ImageRendering.pngData(rawImage)
                            else {
                                throw BundleExporterError.renderFailed(rawKey)
                            }
                            let rawURL = bundleDirectory.appendingPathComponent(
                                rawFileName,
                                isDirectory: false
                            )
                            try StoreFileIO.writeFileAtomically(
                                rawPNG,
                                to: rawURL,
                                ensureParentDirectory: false,
                                fileManager: fm
                            )
                            rawCropByNumber[item.number] = rawFileName
                        }
                    }
                }
            }

            var itemByNumber: [Int: DeliveryItem] = [:]
            for item in plan.items {
                try autoreleasepool {
                    if itemByNumber[item.number] == nil {
                        itemByNumber[item.number] = item
                    }
                    let sourceURL = store.cropURL(for: item.fragment.id)
                    guard fm.fileExists(atPath: sourceURL.path) else {
                        throw BundleExporterError.missingCrop(item.fragment.id)
                    }
                    let destinationURL = bundleDirectory.appendingPathComponent(
                        "crop-\(item.number).png",
                        isDirectory: false
                    )
                    try fm.copyItem(at: sourceURL, to: destinationURL)
                    try StoreFileIO.setFilePermissions(at: destinationURL, fileManager: fm)

                    if let annotations = item.fragment.annotations,
                       !annotations.isEmpty,
                       rawCropByNumber[item.number] == nil
                    {
                        throw BundleExporterError.missingFrame(item.fragment.sessionID)
                    }
                }
            }

            var sheetByNumber: [Int: String] = [:]
            for image in plan.images where image.kind == .sheet {
                try autoreleasepool {
                    let sheetKey = image.fileName.hasSuffix(".png")
                        ? String(image.fileName.dropLast(4))
                        : image.fileName
                    var cells: [(number: Int, image: CGImage)] = []
                    cells.reserveCapacity(image.numbers.count)
                    for number in image.numbers {
                        guard let item = itemByNumber[number] else {
                            throw BundleExporterError.renderFailed(sheetKey)
                        }
                        let cropURL = store.cropURL(for: item.fragment.id)
                        guard let cropImage = ImageRendering.loadImage(at: cropURL) else {
                            throw BundleExporterError.missingCrop(item.fragment.id)
                        }
                        cells.append((number: number, image: cropImage))
                        if sheetByNumber[number] == nil {
                            sheetByNumber[number] = image.fileName
                        }
                    }
                    guard let sheetImage = ImageRendering.contactSheet(cells),
                          let png = ImageRendering.pngData(sheetImage)
                    else {
                        throw BundleExporterError.renderFailed(sheetKey)
                    }
                    let sheetURL = bundleDirectory.appendingPathComponent(
                        image.fileName,
                        isDirectory: false
                    )
                    try StoreFileIO.writeFileAtomically(
                        png,
                        to: sheetURL,
                        ensureParentDirectory: false,
                        fileManager: fm
                    )
                }
            }

            let detailsText = PromptComposer.compose(
                plan: plan,
                bundleDirectory: bundleDirectory,
                language: language
            )
            let detailsURL = bundleDirectory.appendingPathComponent(
                "annotations.md",
                isDirectory: false
            )
            try StoreFileIO.writeFileAtomically(
                Data(detailsText.utf8),
                to: detailsURL,
                ensureParentDirectory: false,
                fileManager: fm
            )

            let promptText = PromptComposer.composeDraft(
                plan: plan,
                detailsURL: detailsURL,
                language: language
            )
            let promptURL = bundleDirectory.appendingPathComponent("prompt.md", isDirectory: false)
            try StoreFileIO.writeFileAtomically(
                Data(promptText.utf8),
                to: promptURL,
                ensureParentDirectory: false,
                fileManager: fm
            )

            let manifestItems: [BundleManifestItem] = plan.items.map { item in
                let fragment = item.fragment
                let session = sessionByID[fragment.sessionID]
                let overviewIndex = sessionIndexByID[fragment.sessionID] ?? 1
                let app = PromptComposer.appDisplayName(
                    for: fragment,
                    session: session,
                    language: language
                )
                let rawBundleID = (fragment.window != nil)
                    ? fragment.window?.bundleID
                    : session?.frontmostApp?.bundleID
                let bundleID = (rawBundleID?.isEmpty == false) ? rawBundleID : nil
                let windowTitle = (fragment.window?.title?.isEmpty == false)
                    ? fragment.window?.title
                    : nil

                let annotations = (fragment.annotations?.isEmpty == false)
                    ? fragment.annotations
                    : nil

                return BundleManifestItem(
                    number: item.number,
                    fragmentID: fragment.id,
                    note: fragment.note,
                    app: app,
                    bundleID: bundleID,
                    windowTitle: windowTitle,
                    region: fragment.region,
                    rect: fragment.rect,
                    frameSize: session?.frameSize ?? PixelSize(width: 0, height: 0),
                    nearbyText: fragment.nearbyText,
                    overview: "overview-\(overviewIndex).png",
                    crop: "crop-\(item.number).png",
                    rawCrop: rawCropByNumber[item.number],
                    sheet: sheetByNumber[item.number],
                    annotations: annotations
                )
            }

            let manifestImages: [BundleManifestImage] = plan.images.map { image in
                BundleManifestImage(
                    file: image.fileName,
                    kind: image.kind,
                    numbers: image.numbers,
                    attached: image.attached
                )
            }

            let manifest = BundleManifest(
                schema: "markode.bundle/1",
                createdAt: now,
                language: language,
                items: manifestItems,
                images: manifestImages
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let manifestData = try encoder.encode(manifest)
            let manifestURL = bundleDirectory.appendingPathComponent(
                "manifest.json",
                isDirectory: false
            )
            try StoreFileIO.writeFileAtomically(
                manifestData,
                to: manifestURL,
                ensureParentDirectory: false,
                fileManager: fm
            )

            let attachmentURLs = plan.attachedImages.map {
                bundleDirectory.appendingPathComponent($0.fileName, isDirectory: false)
            }
            let imageURLs = plan.images.map {
                bundleDirectory.appendingPathComponent($0.fileName, isDirectory: false)
            }

            return ExportedBundle(
                directory: bundleDirectory,
                manifestURL: manifestURL,
                detailsURL: detailsURL,
                promptText: promptText,
                attachmentURLs: attachmentURLs,
                imageURLs: imageURLs
            )
        } catch let exporterError as BundleExporterError {
            try? fm.removeItem(at: bundleDirectory)
            throw exporterError
        } catch {
            try? fm.removeItem(at: bundleDirectory)
            throw BundleExporterError.io(String(describing: error))
        }
    }

    private static func makeUniqueBundleDirectory(
        under root: URL,
        timestamp: String,
        fileManager: FileManager
    ) throws -> URL {
        while true {
            let suffix = String(UUID().uuidString.lowercased().prefix(6))
            let candidate = root.appendingPathComponent(
                "\(timestamp)-\(suffix)",
                isDirectory: true
            )
            do {
                try fileManager.createDirectory(
                    at: candidate,
                    withIntermediateDirectories: false,
                    attributes: [.posixPermissions: StoreFileIO.directoryPermissions]
                )
                try fileManager.setAttributes(
                    [.posixPermissions: StoreFileIO.directoryPermissions],
                    ofItemAtPath: candidate.path
                )
                return candidate
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                throw BundleExporterError.io(String(describing: error))
            }
        }
    }
}
