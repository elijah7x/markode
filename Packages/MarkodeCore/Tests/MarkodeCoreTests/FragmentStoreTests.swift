import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct FragmentStoreTests {
    private func makeTempRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("markode-store-tests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test
    func persistenceNumberingMutationsAndCleanup() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_000_010)
        let t2 = Date(timeIntervalSince1970: 1_700_000_020)
        let tDelivered = Date(timeIntervalSince1970: 1_700_000_100)

        let session = CaptureSession(
            createdAt: t0,
            frontmostApp: AppContext(name: "Safari", bundleID: "com.apple.Safari"),
            frameSize: PixelSize(width: 800, height: 600),
            scale: 2.0,
            windows: []
        )
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47])

        try await store.addSession(session, framePNG: fakePNG)
        // Adding same session twice is a no-op
        try await store.addSession(session, framePNG: Data([0x00]))
        #expect(await store.snapshot().sessions.count == 1)
        #expect(try Data(contentsOf: store.frameURL(for: session.id)) == fakePNG)

        let f1 = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 10, y: 10, width: 50, height: 50),
            note: "First issue",
            window: nil,
            region: .topLeft,
            nearbyText: ["Save"],
            cropPNG: fakePNG,
            createdAt: t1
        )
        let f2 = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 100, y: 100, width: 60, height: 40),
            note: "Second issue",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: t2
        )

        #expect(f1.number == 1)
        #expect(f2.number == 2)
        #expect(f1.status == .staged)

        // Second store on same root sees equal snapshot
        let snap1 = await store.snapshot()
        let store2 = try FragmentStore(root: root)
        let snap2 = await store2.snapshot()
        #expect(snap2 == snap1)

        // updateNote
        try await store.updateNote(f1.id, note: "Updated note")
        #expect(await store.snapshot().fragments.first(where: { $0.id == f1.id })?.note == "Updated note")

        let missingFragID = UUID()
        await #expect(throws: FragmentStoreError.unknownFragment(missingFragID)) {
            try await store.updateNote(missingFragID, note: "Nope")
        }

        // setStatus sets and clears deliveredAt
        try await store.setStatus([f1.id], to: .delivered, at: tDelivered)
        let deliveredFrag = try #require(await store.snapshot().fragments.first { $0.id == f1.id })
        #expect(deliveredFrag.status == .delivered)
        #expect(deliveredFrag.deliveredAt == tDelivered)

        try await store.setStatus([f1.id], to: .staged)
        let restagedFrag = try #require(await store.snapshot().fragments.first { $0.id == f1.id })
        #expect(restagedFrag.status == .staged)
        #expect(restagedFrag.deliveredAt == nil)

        // delete removes crop folder, then session folder when last fragment is deleted
        let f1Folder = store.cropURL(for: f1.id).deletingLastPathComponent()
        let f2Folder = store.cropURL(for: f2.id).deletingLastPathComponent()
        let sessionFolder = store.frameURL(for: session.id).deletingLastPathComponent()

        try await store.delete([f1.id])
        #expect(!FileManager.default.fileExists(atPath: f1Folder.path))
        #expect(FileManager.default.fileExists(atPath: f2Folder.path))
        #expect(FileManager.default.fileExists(atPath: sessionFolder.path))
        #expect(await store.snapshot().sessions.count == 1)

        try await store.delete([f2.id])
        #expect(!FileManager.default.fileExists(atPath: f2Folder.path))
        #expect(!FileManager.default.fileExists(atPath: sessionFolder.path))
        #expect(await store.snapshot().fragments.isEmpty)
        #expect(await store.snapshot().sessions.isEmpty)
    }

    @Test
    func unknownSessionThrows() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let missingSessionID = UUID()
        await #expect(throws: FragmentStoreError.unknownSession(missingSessionID)) {
            _ = try await store.addFragment(
                sessionID: missingSessionID,
                rect: PixelRect(x: 0, y: 0, width: 10, height: 10),
                note: "orphan",
                window: nil,
                region: nil,
                nearbyText: [],
                cropPNG: Data([0x01])
            )
        }
    }

    @Test
    func corruptPoolIsRenamedAndStartsEmpty() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try Data("{not valid json".utf8).write(to: poolURL)

        let store = try FragmentStore(root: root)
        #expect(await store.snapshot() == .empty)
        #expect(!FileManager.default.fileExists(atPath: poolURL.path))

        let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        let corruptFiles = entries.filter { $0.hasPrefix("pool.corrupt-") && $0.hasSuffix(".json") }
        #expect(corruptFiles.count == 1)
    }

    @Test
    func pruneRemovesExpiredStagedDeliveredAndBundles() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)
        let day: TimeInterval = 86_400
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let session = CaptureSession(
            createdAt: now.addingTimeInterval(-30 * day),
            frontmostApp: AppContext(name: "Safari", bundleID: "com.apple.Safari"),
            frameSize: PixelSize(width: 800, height: 600),
            scale: 2.0,
            windows: []
        )
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47])
        try await store.addSession(session, framePNG: fakePNG)

        let oldDelivered = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 10, y: 10, width: 50, height: 50),
            note: "Old delivered",
            window: nil,
            region: .topLeft,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: now.addingTimeInterval(-12 * day)
        )
        let recentDelivered = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 80, y: 80, width: 50, height: 50),
            note: "Recently delivered despite old creation",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: now.addingTimeInterval(-12 * day)
        )
        let oldStaged = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 150, y: 150, width: 50, height: 50),
            note: "Old staged",
            window: nil,
            region: .bottomRight,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: now.addingTimeInterval(-30 * day)
        )
        let recentStaged = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 220, y: 220, width: 50, height: 50),
            note: "Recent staged",
            window: nil,
            region: .bottomLeft,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: now.addingTimeInterval(-2 * day)
        )

        let tenDaysAgo = now.addingTimeInterval(-10 * day)
        let oneDayAgo = now.addingTimeInterval(-1 * day)
        try await store.setStatus([oldDelivered.id], to: .delivered, at: tenDaysAgo)
        try await store.setStatus([recentDelivered.id], to: .delivered, at: oneDayAgo)

        let oldBundle = store.bundlesDirectory.appendingPathComponent("old", isDirectory: true)
        let newBundle = store.bundlesDirectory.appendingPathComponent("new", isDirectory: true)
        let strayFile = store.bundlesDirectory.appendingPathComponent("stray.txt", isDirectory: false)
        try fm.createDirectory(at: oldBundle, withIntermediateDirectories: true)
        try fm.createDirectory(at: newBundle, withIntermediateDirectories: true)
        try Data("stray".utf8).write(to: strayFile)
        try fm.setAttributes(
            [.creationDate: tenDaysAgo, .modificationDate: tenDaysAgo],
            ofItemAtPath: oldBundle.path
        )

        let summary = try await store.prune(before: now.addingTimeInterval(-7 * day))
        #expect(summary == PruneSummary(fragments: 2, bundles: 1))

        let snap = await store.snapshot()
        #expect(snap.fragments.map(\.id) == [recentDelivered.id, recentStaged.id])
        #expect(snap.sessions.map(\.id) == [session.id])

        let oldDeliveredFolder = store.cropURL(for: oldDelivered.id).deletingLastPathComponent()
        let recentDeliveredFolder = store.cropURL(for: recentDelivered.id).deletingLastPathComponent()
        let oldStagedFolder = store.cropURL(for: oldStaged.id).deletingLastPathComponent()
        let recentStagedFolder = store.cropURL(for: recentStaged.id).deletingLastPathComponent()
        let sessionFolder = store.frameURL(for: session.id).deletingLastPathComponent()
        #expect(!fm.fileExists(atPath: oldDeliveredFolder.path))
        #expect(fm.fileExists(atPath: recentDeliveredFolder.path))
        #expect(!fm.fileExists(atPath: oldStagedFolder.path))
        #expect(fm.fileExists(atPath: recentStagedFolder.path))
        #expect(fm.fileExists(atPath: sessionFolder.path))

        #expect(!fm.fileExists(atPath: oldBundle.path))
        #expect(fm.fileExists(atPath: newBundle.path))
        #expect(fm.fileExists(atPath: strayFile.path))
    }

    @Test
    func pruneRemovesSessionWhenAllStagedAndDeliveredExpire() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)
        let day: TimeInterval = 86_400
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cutoff = now.addingTimeInterval(-7 * day)
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47])
        let rect = PixelRect(x: 10, y: 10, width: 40, height: 40)

        let expiredSession = CaptureSession(
            createdAt: now.addingTimeInterval(-14 * day),
            frontmostApp: AppContext(name: "Safari", bundleID: "com.apple.Safari"),
            frameSize: PixelSize(width: 800, height: 600),
            scale: 2.0,
            windows: []
        )
        let boundarySession = CaptureSession(
            createdAt: now.addingTimeInterval(-14 * day),
            frontmostApp: AppContext(name: "Xcode", bundleID: "com.apple.dt.Xcode"),
            frameSize: PixelSize(width: 800, height: 600),
            scale: 2.0,
            windows: []
        )
        try await store.addSession(expiredSession, framePNG: fakePNG)
        try await store.addSession(boundarySession, framePNG: fakePNG)

        let expiredStaged = try await store.addFragment(
            sessionID: expiredSession.id,
            rect: rect,
            note: "Expired staged",
            window: nil,
            region: .topLeft,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: cutoff.addingTimeInterval(-1)
        )
        let expiredDelivered = try await store.addFragment(
            sessionID: expiredSession.id,
            rect: rect,
            note: "Expired delivered",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: cutoff.addingTimeInterval(-2 * day)
        )
        try await store.setStatus([expiredDelivered.id], to: .delivered, at: cutoff.addingTimeInterval(-1))

        let boundaryStaged = try await store.addFragment(
            sessionID: boundarySession.id,
            rect: rect,
            note: "Boundary staged",
            window: nil,
            region: .topRight,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: cutoff
        )
        let boundaryDelivered = try await store.addFragment(
            sessionID: boundarySession.id,
            rect: rect,
            note: "Boundary delivered",
            window: nil,
            region: .bottomRight,
            nearbyText: [],
            cropPNG: fakePNG,
            createdAt: cutoff.addingTimeInterval(-2 * day)
        )
        try await store.setStatus([boundaryDelivered.id], to: .delivered, at: cutoff)

        let summary = try await store.prune(before: cutoff)
        #expect(summary == PruneSummary(fragments: 2, bundles: 0))

        let snap = await store.snapshot()
        #expect(snap.fragments.map(\.id) == [boundaryStaged.id, boundaryDelivered.id])
        #expect(snap.sessions.map(\.id) == [boundarySession.id])

        #expect(!fm.fileExists(atPath: store.cropURL(for: expiredStaged.id).deletingLastPathComponent().path))
        #expect(!fm.fileExists(atPath: store.cropURL(for: expiredDelivered.id).deletingLastPathComponent().path))
        #expect(!fm.fileExists(atPath: store.frameURL(for: expiredSession.id).deletingLastPathComponent().path))
        #expect(fm.fileExists(atPath: store.cropURL(for: boundaryStaged.id).deletingLastPathComponent().path))
        #expect(fm.fileExists(atPath: store.cropURL(for: boundaryDelivered.id).deletingLastPathComponent().path))
        #expect(fm.fileExists(atPath: store.frameURL(for: boundarySession.id).deletingLastPathComponent().path))
    }

    @Test
    func deleteAllBundlesRemovesEveryBundleFolder() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)

        let bundleA = store.bundlesDirectory.appendingPathComponent("bundle-a", isDirectory: true)
        let bundleB = store.bundlesDirectory.appendingPathComponent("bundle-b", isDirectory: true)
        let strayFile = store.bundlesDirectory.appendingPathComponent("stray.txt", isDirectory: false)
        try fm.createDirectory(at: bundleA, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundleB, withIntermediateDirectories: true)
        try Data("stray".utf8).write(to: strayFile)

        let removed = try await store.deleteAllBundles()
        #expect(removed == 2)
        #expect(!fm.fileExists(atPath: bundleA.path))
        #expect(!fm.fileExists(atPath: bundleB.path))
        #expect(fm.fileExists(atPath: strayFile.path))
        #expect(fm.fileExists(atPath: store.bundlesDirectory.path))
    }

    @Test
    func addFragmentInSessionStoresSessionWithItsFragment() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rect = PixelRect(x: 4, y: 4, width: 20, height: 20)

        // An expired delivered item in an older session, so a prune has something to delete.
        let oldSession = CaptureSession(frontmostApp: nil, frameSize: PixelSize(width: 80, height: 60), scale: 2.0, windows: [])
        try await store.addSession(oldSession, framePNG: Data([0x01]))
        let expired = try await store.addFragment(
            sessionID: oldSession.id, rect: rect, note: "old", window: nil, region: nil,
            nearbyText: [], cropPNG: Data([0x02]), createdAt: now.addingTimeInterval(-10 * 86_400)
        )
        try await store.setStatus([expired.id], to: .delivered, at: now.addingTimeInterval(-10 * 86_400))

        let session = CaptureSession(frontmostApp: nil, frameSize: PixelSize(width: 80, height: 60), scale: 2.0, windows: [])
        let framePNG = Data([0x89, 0x50, 0x4E, 0x47])
        let first = try await store.addFragment(
            in: session, framePNG: framePNG, rect: rect, note: "a", window: nil, region: nil,
            nearbyText: [], cropPNG: Data([0x03]), createdAt: now
        )
        let second = try await store.addFragment(
            in: session, framePNG: Data([0x00]), rect: rect, note: "b", window: nil, region: nil,
            nearbyText: [], cropPNG: Data([0x04]), createdAt: now
        )

        // The second call reuses the stored session and keeps its frame.
        #expect(try Data(contentsOf: store.frameURL(for: session.id)) == framePNG)
        #expect(first.number + 1 == second.number)

        let summary = try await store.prune(before: now.addingTimeInterval(-7 * 86_400))
        #expect(summary == PruneSummary(fragments: 1, bundles: 0))

        let snapshot = await store.snapshot()
        #expect(snapshot.sessions.map(\.id) == [session.id])
        #expect(snapshot.fragments.map(\.id) == [first.id, second.id])
        #expect(snapshot.fragments.allSatisfy { $0.sessionID == session.id })
    }

    @Test
    func updateNearbyTextPersistsAndUnknownThrows() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let session = CaptureSession(
            frontmostApp: nil,
            frameSize: PixelSize(width: 100, height: 80),
            scale: 2.0,
            windows: []
        )
        let fragment = try await store.addFragment(
            in: session,
            framePNG: Data([0x89, 0x50, 0x4E, 0x47]),
            rect: PixelRect(x: 10, y: 10, width: 30, height: 20),
            note: "Button label",
            window: nil,
            region: .center,
            nearbyText: [],
            cropPNG: Data([0x01])
        )
        #expect(fragment.nearbyText.isEmpty)

        let updatedLines = ["Submit", "Cancel"]
        try await store.updateNearbyText(fragment.id, lines: updatedLines)
        #expect(await store.snapshot().fragments.first?.nearbyText == updatedLines)

        let reloaded = try FragmentStore(root: root)
        #expect(await reloaded.snapshot().fragments.first?.nearbyText == updatedLines)

        let missingID = UUID()
        await #expect(throws: FragmentStoreError.unknownFragment(missingID)) {
            try await store.updateNearbyText(missingID, lines: ["Ignored"])
        }
    }

    @Test
    func addFragmentInSessionRollsBackWhenSavingFails() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let fm = FileManager.default
        // A directory in pool.json's place makes the atomic pool write fail.
        try fm.createDirectory(at: root.appendingPathComponent("pool.json", isDirectory: true), withIntermediateDirectories: true)

        let session = CaptureSession(frontmostApp: nil, frameSize: PixelSize(width: 80, height: 60), scale: 2.0, windows: [])
        await #expect(throws: FragmentStoreError.self) {
            _ = try await store.addFragment(
                in: session, framePNG: Data([0x01]), rect: PixelRect(x: 1, y: 1, width: 10, height: 10),
                note: "a", window: nil, region: nil, nearbyText: [], cropPNG: Data([0x02])
            )
        }

        let snapshot = await store.snapshot()
        #expect(snapshot.sessions.isEmpty)
        #expect(snapshot.fragments.isEmpty)
        #expect(snapshot.nextNumber == 1)
        #expect(!fm.fileExists(atPath: store.frameURL(for: session.id).deletingLastPathComponent().path))
        let crops = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("fragments").path)
        #expect(crops.isEmpty)
    }

    private func fragmentObjects(at poolURL: URL) throws -> [[String: Any]] {
        let data = try Data(contentsOf: poolURL)
        let poolJSON = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(poolJSON["fragments"] as? [[String: Any]])
    }

    @Test
    func annotationsPersistAndReloadAcrossStoreInstances() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let rect = PixelRect(x: 10, y: 10, width: 30, height: 20)
        let annotations: [FragmentAnnotation] = [
            .arrow(from: PixelPoint(x: 12, y: 12), to: PixelPoint(x: 45, y: 38)),
            .rect(PixelRect(x: 14, y: 14, width: 8, height: 6)),
            .highlight(points: [PixelPoint(x: 20, y: 18), PixelPoint(x: 26, y: 18), PixelPoint(x: 26, y: 24)]),
        ]
        let secondAnnotations: [FragmentAnnotation] = [
            .arrow(from: PixelPoint(x: 11, y: 11), to: PixelPoint(x: 39, y: 29)),
        ]
        let session = CaptureSession(
            createdAt: t0,
            frontmostApp: nil,
            frameSize: PixelSize(width: 80, height: 60),
            scale: 2.0,
            windows: []
        )

        // Both addFragment overloads take annotations ahead of createdAt and keep them on the fragment.
        let first = try await store.addFragment(
            in: session,
            framePNG: Data([0x89, 0x50, 0x4E, 0x47]),
            rect: rect,
            note: "Arrow to the clipped label",
            window: nil,
            region: .topLeft,
            nearbyText: ["Save"],
            cropPNG: Data([0x01]),
            annotations: annotations,
            createdAt: t0
        )
        #expect(first.annotations == annotations)

        let second = try await store.addFragment(
            sessionID: session.id,
            rect: rect,
            note: "Only an arrow",
            window: nil,
            region: nil,
            nearbyText: [],
            cropPNG: Data([0x02]),
            annotations: secondAnnotations,
            createdAt: t0.addingTimeInterval(10)
        )
        #expect(second.annotations == secondAnnotations)

        // pool.json carries them under "annotations" on each fragment.
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        let stored = try fragmentObjects(at: poolURL)
        let storedFirst = try #require(stored.first { $0["id"] as? String == first.id.uuidString })
        let storedSecond = try #require(stored.first { $0["id"] as? String == second.id.uuidString })
        let kinds = { (fragment: [String: Any]) -> [String]? in
            (fragment["annotations"] as? [[String: Any]])?.compactMap { $0["kind"] as? String }
        }
        #expect(kinds(storedFirst) == ["arrow", "rect", "highlight"])
        #expect(kinds(storedSecond) == ["arrow"])

        // A fresh store instance reloads them identically.
        let reloaded = try FragmentStore(root: root)
        let snapshot = await reloaded.snapshot()
        #expect(snapshot.fragments.first(where: { $0.id == first.id })?.annotations == annotations)
        #expect(snapshot.fragments.first(where: { $0.id == second.id })?.annotations == secondAnnotations)
        #expect(await store.snapshot() == snapshot)

        // In-place mutations keep the annotations.
        try await reloaded.updateNote(first.id, note: "Edited")
        try await reloaded.setStatus([first.id], to: .delivered, at: t0.addingTimeInterval(60))
        try await reloaded.updateNearbyText(second.id, lines: ["Cancel"])
        let mutated = try #require(await reloaded.snapshot().fragments.first { $0.id == first.id })
        #expect(mutated.note == "Edited")
        #expect(mutated.status == .delivered)
        #expect(mutated.annotations == annotations)
        let third = try FragmentStore(root: root)
        #expect(await third.snapshot().fragments.first(where: { $0.id == second.id })?.annotations == secondAnnotations)
    }

    @Test
    func fragmentsWithoutAnnotationsStayNilAndOmitTheKey() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let session = CaptureSession(frontmostApp: nil, frameSize: PixelSize(width: 80, height: 60), scale: 2.0, windows: [])
        try await store.addSession(session, framePNG: Data([0x89, 0x50, 0x4E, 0x47]))
        let rect = PixelRect(x: 4, y: 4, width: 20, height: 20)

        let viaSession = try await store.addFragment(
            in: session, framePNG: Data([0x00]), rect: rect, note: "a", window: nil, region: nil,
            nearbyText: [], cropPNG: Data([0x01])
        )
        let viaID = try await store.addFragment(
            sessionID: session.id, rect: rect, note: "b", window: nil, region: nil, nearbyText: [], cropPNG: Data([0x02])
        )
        #expect(viaSession.annotations == nil)
        #expect(viaID.annotations == nil)

        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        let stored = try fragmentObjects(at: poolURL)
        #expect(stored.count == 2)
        #expect(stored.allSatisfy({ !$0.keys.contains("annotations") }))
        let poolText = try String(contentsOf: poolURL, encoding: .utf8)
        #expect(!poolText.contains("annotations"))

        let reloaded = try FragmentStore(root: root)
        let snapshot = await reloaded.snapshot()
        #expect(snapshot.fragments.count == 2)
        #expect(snapshot.fragments.allSatisfy({ $0.annotations == nil }))
    }

    @Test
    func legacyPoolWithoutAnnotationsKeyDecodesCleanly() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let sessionID = "11111111-2222-3333-4444-555555555555"
        let fragmentID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        // A pool.json as written before annotations existed: fragments have no "annotations" key.
        let legacyJSON = """
        {
          "schema" : 1,
          "nextNumber" : 2,
          "sessions" : [
            {
              "createdAt" : "2026-12-01T08:00:00Z",
              "frameSize" : { "height" : 600, "width" : 800 },
              "id" : "\(sessionID)",
              "scale" : 2,
              "windows" : [ ]
            }
          ],
          "fragments" : [
            {
              "createdAt" : "2026-12-01T08:00:00Z",
              "id" : "\(fragmentID)",
              "nearbyText" : [ "Save" ],
              "note" : "Legacy",
              "number" : 1,
              "rect" : { "height" : 50, "width" : 50, "x" : 10, "y" : 10 },
              "region" : "top-left",
              "sessionID" : "\(sessionID)",
              "status" : "staged"
            }
          ]
        }
        """
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try Data(legacyJSON.utf8).write(to: poolURL)

        let store = try FragmentStore(root: root)
        let snapshot = await store.snapshot()
        #expect(snapshot.sessions.count == 1)
        #expect(snapshot.fragments.count == 1)
        let fragment = try #require(snapshot.fragments.first)
        #expect(fragment.id == UUID(uuidString: fragmentID))
        #expect(fragment.number == 1)
        #expect(fragment.note == "Legacy")
        #expect(fragment.annotations == nil)
        // The file was not quarantined as corrupt.
        #expect(fm.fileExists(atPath: poolURL.path))
        #expect(try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("pool.corrupt-") }.isEmpty)

        // Re-saving keeps the key absent.
        try await store.updateNote(fragment.id, note: "Edited")
        let rewritten = try fragmentObjects(at: poolURL)
        #expect(rewritten.count == 1)
        #expect(rewritten[0]["note"] as? String == "Edited")
        #expect(!rewritten[0].keys.contains("annotations"))
        #expect(await store.snapshot().nextNumber == 2)
    }
}
