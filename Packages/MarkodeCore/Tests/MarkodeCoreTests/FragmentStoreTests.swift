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

    private func posixMode(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        return permissions.intValue & 0o777
    }

    @Test
    func corruptPoolIsRenamedAndStartsEmpty() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try Data("{not valid json".utf8).write(to: poolURL)

        let store = try FragmentStore(root: root)
        #expect(store.didRecoverFromCorruption)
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

    @Test
    func sessionWindowTitlesStrippedOnSaveWhileFragmentTitleKept() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try FragmentStore(root: root)
        let markedWindow = WindowContext(
            windowID: 1,
            appName: "Figma",
            bundleID: "com.figma.Desktop",
            title: "Design Mockup",
            frame: PixelRect(x: 0, y: 0, width: 400, height: 300)
        )
        let backgroundWindow = WindowContext(
            windowID: 2,
            appName: "Mail",
            bundleID: "com.apple.mail",
            title: "Private Inbox Subject",
            frame: PixelRect(x: 400, y: 0, width: 400, height: 300)
        )
        let session = CaptureSession(
            frontmostApp: AppContext(name: "Figma", bundleID: "com.figma.Desktop"),
            frameSize: PixelSize(width: 800, height: 600),
            scale: 2.0,
            windows: [markedWindow, backgroundWindow]
        )

        let fragment = try await store.addFragment(
            in: session,
            framePNG: Data([0x89, 0x50, 0x4E, 0x47]),
            rect: PixelRect(x: 10, y: 10, width: 40, height: 40),
            note: "Misaligned header",
            window: markedWindow,
            region: .topLeft,
            nearbyText: [],
            cropPNG: Data([0x01])
        )

        #expect(fragment.window?.title == "Design Mockup")
        let storedSession = try #require(await store.snapshot().session(session.id))
        #expect(storedSession.windows.count == 2)
        #expect(storedSession.windows.allSatisfy { $0.title == nil })
        #expect(storedSession.windows.map(\.appName) == ["Figma", "Mail"])

        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        let poolText = try String(contentsOf: poolURL, encoding: .utf8)
        #expect(!poolText.contains("\n"))
        #expect(!poolText.contains("Private Inbox Subject"))
        #expect(poolText.contains("Design Mockup"))

        let reloaded = try FragmentStore(root: root)
        let reloadedSession = try #require(await reloaded.snapshot().session(session.id))
        #expect(reloadedSession.windows.allSatisfy { $0.title == nil })
        #expect(await reloaded.snapshot().fragments.first?.window?.title == "Design Mockup")
    }

    @Test
    func existingSessionWindowTitlesStrippedOnLoadAndPoolRewrittenOnce() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let sessionID = "11111111-2222-3333-4444-555555555555"
        let fragmentID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let legacyWithTitles = """
        {
          "schema" : 1,
          "nextNumber" : 2,
          "sessions" : [
            {
              "createdAt" : "2026-12-01T08:00:00Z",
              "frameSize" : { "height" : 600, "width" : 800 },
              "id" : "\(sessionID)",
              "scale" : 2,
              "windows" : [
                {
                  "appName" : "Safari",
                  "bundleID" : "com.apple.Safari",
                  "frame" : { "height" : 600, "width" : 800, "x" : 0, "y" : 0 },
                  "title" : "Secret Bank Account",
                  "windowID" : 42
                }
              ]
            }
          ],
          "fragments" : [
            {
              "createdAt" : "2026-12-01T08:00:00Z",
              "id" : "\(fragmentID)",
              "nearbyText" : [ ],
              "note" : "Fix button",
              "number" : 1,
              "rect" : { "height" : 50, "width" : 50, "x" : 10, "y" : 10 },
              "sessionID" : "\(sessionID)",
              "status" : "staged",
              "window" : {
                "appName" : "Xcode",
                "bundleID" : "com.apple.dt.Xcode",
                "frame" : { "height" : 600, "width" : 800, "x" : 0, "y" : 0 },
                "title" : "Marked Window Title",
                "windowID" : 99
              }
            }
          ]
        }
        """
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try Data(legacyWithTitles.utf8).write(to: poolURL)

        let store = try FragmentStore(root: root)
        #expect(!store.didRecoverFromCorruption)
        let snapshot = await store.snapshot()
        #expect(snapshot.sessions.first?.windows.first?.title == nil)
        #expect(snapshot.fragments.first?.window?.title == "Marked Window Title")

        let rewrittenText = try String(contentsOf: poolURL, encoding: .utf8)
        #expect(!rewrittenText.contains("Secret Bank Account"))
        #expect(rewrittenText.contains("Marked Window Title"))
        #expect(!rewrittenText.contains("\n"))
        #expect(try posixMode(of: poolURL) == 0o600)

        // When no session window titles exist, loading does not rewrite pool.json.
        let cleanRoot = makeTempRoot()
        defer { try? fm.removeItem(at: cleanRoot) }
        try fm.createDirectory(at: cleanRoot, withIntermediateDirectories: true)
        let cleanPoolURL = cleanRoot.appendingPathComponent("pool.json", isDirectory: false)
        let prettyWithoutTitles = """
        {
          "schema" : 1,
          "nextNumber" : 1,
          "sessions" : [ ],
          "fragments" : [ ]
        }
        """
        try Data(prettyWithoutTitles.utf8).write(to: cleanPoolURL)
        _ = try FragmentStore(root: cleanRoot)
        #expect(try String(contentsOf: cleanPoolURL, encoding: .utf8) == prettyWithoutTitles)
    }

    @Test
    func newerSchemaRefusedWithFilesIntact() throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let sessionsDir = root.appendingPathComponent("sessions/keep", isDirectory: true)
        let fragmentsDir = root.appendingPathComponent("fragments/keep", isDirectory: true)
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fragmentsDir, withIntermediateDirectories: true)

        let frameFile = sessionsDir.appendingPathComponent("frame.png", isDirectory: false)
        let cropFile = fragmentsDir.appendingPathComponent("crop.png", isDirectory: false)
        try Data([0x01, 0x02]).write(to: frameFile)
        try Data([0x03, 0x04]).write(to: cropFile)

        // Intentionally uses a future schema and incompatible shape to ensure schema is read first.
        let futurePool = Data(#"{"schema":99,"futureLayout":true}"#.utf8)
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try futurePool.write(to: poolURL)

        do {
            _ = try FragmentStore(root: root)
            Issue.record("Expected FragmentStoreError.newerSchema")
        } catch let error as FragmentStoreError {
            #expect(error == .newerSchema)
            let description = error.localizedDescription
            #expect(!description.isEmpty)
            #expect(description.localizedCaseInsensitiveContains("newer"))
        }

        #expect(try Data(contentsOf: poolURL) == futurePool)
        #expect(try Data(contentsOf: frameFile) == Data([0x01, 0x02]))
        #expect(try Data(contentsOf: cropFile) == Data([0x03, 0x04]))
        let rootEntries = try fm.contentsOfDirectory(atPath: root.path)
        #expect(rootEntries.filter { $0.hasPrefix("pool.corrupt-") }.isEmpty)
        #expect(rootEntries.filter { $0.hasPrefix("recovered-") }.isEmpty)
    }

    @Test
    func corruptPoolMovesSessionsAndFragmentsAsideAndRecreatesEmptyFolders() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let sessionID = UUID().uuidString
        let fragmentID = UUID().uuidString
        let frameURL = root
            .appendingPathComponent("sessions/\(sessionID)/frame.png", isDirectory: false)
        let cropURL = root
            .appendingPathComponent("fragments/\(fragmentID)/crop.png", isDirectory: false)
        try fm.createDirectory(at: frameURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: cropURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let frameBytes = Data([0xAA, 0xBB])
        let cropBytes = Data([0xCC, 0xDD])
        let corruptBytes = Data("{corrupt json".utf8)
        try frameBytes.write(to: frameURL)
        try cropBytes.write(to: cropURL)
        try corruptBytes.write(to: root.appendingPathComponent("pool.json", isDirectory: false))

        let store = try FragmentStore(root: root)
        #expect(store.didRecoverFromCorruption)
        #expect(await store.snapshot() == .empty)

        let entries = try fm.contentsOfDirectory(atPath: root.path)
        let corruptFiles = entries.filter { $0.hasPrefix("pool.corrupt-") && $0.hasSuffix(".json") }
        let recoveredDirs = entries.filter { $0.hasPrefix("recovered-") }
        #expect(corruptFiles.count == 1)
        #expect(recoveredDirs.count == 1)

        let recoveredRoot = root.appendingPathComponent(try #require(recoveredDirs.first), isDirectory: true)
        let movedFrame = recoveredRoot.appendingPathComponent("sessions/\(sessionID)/frame.png")
        let movedCrop = recoveredRoot.appendingPathComponent("fragments/\(fragmentID)/crop.png")
        #expect(try Data(contentsOf: movedFrame) == frameBytes)
        #expect(try Data(contentsOf: movedCrop) == cropBytes)

        let sessionsContents = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("sessions").path)
        let fragmentsContents = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("fragments").path)
        #expect(sessionsContents.isEmpty)
        #expect(fragmentsContents.isEmpty)
    }

    @Test
    func recoveredPoolRetentionCountsFromRecovery() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("markode-recover-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        _ = try FragmentStore(root: root)
        let poolURL = root.appendingPathComponent("pool.json")
        try Data("{corrupt".utf8).write(to: poolURL)
        let old = Date(timeIntervalSinceNow: -30 * 86_400)
        try fm.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: poolURL.path)

        let store = try FragmentStore(root: root)
        _ = try await store.prune(before: Date(timeIntervalSinceNow: -86_400))
        let names = try fm.contentsOfDirectory(atPath: root.path)
        #expect(names.contains { $0.hasPrefix("pool.corrupt-") })
        #expect(names.contains { $0.hasPrefix("recovered-") })
    }

    @Test
    func failedRecoveryKeepsDamagedPoolForNextLaunch() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("markode-recover-\(UUID().uuidString)")
        let fragments = root.appendingPathComponent("fragments")
        func chmod(_ mode: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/chmod")
            process.arguments = [mode, "everyone deny delete", fragments.path]
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
        defer { try? fm.removeItem(at: root) }
        _ = try FragmentStore(root: root)
        try Data("image".utf8).write(to: fragments.appendingPathComponent("kept.png"))
        let poolURL = root.appendingPathComponent("pool.json")
        try Data("{corrupt".utf8).write(to: poolURL)

        try chmod("+a")
        #expect(throws: FragmentStoreError.self) { _ = try FragmentStore(root: root) }
        #expect(fm.fileExists(atPath: poolURL.path))
        try chmod("-a")

        let store = try FragmentStore(root: root)
        #expect(store.didRecoverFromCorruption)
        let kept = try fm.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix("fragments/kept.png") }
        #expect(kept.count == 1)
        #expect(kept.first?.hasPrefix("recovered-") == true)
    }

    @Test
    func pruneRemovesExpiredRecoveredFoldersAndCorruptPools() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)
        let day: TimeInterval = 86_400
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cutoff = now.addingTimeInterval(-7 * day)
        let oldDate = now.addingTimeInterval(-10 * day)
        let recentDate = now.addingTimeInterval(-1 * day)

        let oldRecovered = root.appendingPathComponent("recovered-100", isDirectory: true)
        let newRecovered = root.appendingPathComponent("recovered-200", isDirectory: true)
        let oldCorrupt = root.appendingPathComponent("pool.corrupt-100.json", isDirectory: false)
        let newCorrupt = root.appendingPathComponent("pool.corrupt-200.json", isDirectory: false)

        try fm.createDirectory(at: oldRecovered, withIntermediateDirectories: true)
        try fm.createDirectory(at: newRecovered, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: oldCorrupt)
        try Data("new".utf8).write(to: newCorrupt)

        for url in [oldRecovered, oldCorrupt] {
            try fm.setAttributes([.creationDate: oldDate, .modificationDate: oldDate], ofItemAtPath: url.path)
        }
        for url in [newRecovered, newCorrupt] {
            try fm.setAttributes([.creationDate: recentDate, .modificationDate: recentDate], ofItemAtPath: url.path)
        }

        _ = try await store.prune(before: cutoff)

        #expect(!fm.fileExists(atPath: oldRecovered.path))
        #expect(!fm.fileExists(atPath: oldCorrupt.path))
        #expect(fm.fileExists(atPath: newRecovered.path))
        #expect(fm.fileExists(atPath: newCorrupt.path))
    }

    @Test
    func deleteRollsBackPoolWhenSaveFails() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)
        let session = CaptureSession(
            frontmostApp: nil,
            frameSize: PixelSize(width: 80, height: 60),
            scale: 2.0,
            windows: []
        )
        let fragment = try await store.addFragment(
            in: session,
            framePNG: Data([0x01]),
            rect: PixelRect(x: 1, y: 1, width: 10, height: 10),
            note: "keep me",
            window: nil,
            region: nil,
            nearbyText: [],
            cropPNG: Data([0x02])
        )
        let before = await store.snapshot()

        // Replace pool.json with a directory so saving pool.json fails.
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try fm.removeItem(at: poolURL)
        try fm.createDirectory(at: poolURL, withIntermediateDirectories: true)

        await #expect(throws: FragmentStoreError.self) {
            try await store.delete([fragment.id])
        }

        #expect(await store.snapshot() == before)
        #expect(fm.fileExists(atPath: store.cropURL(for: fragment.id).path))
        #expect(fm.fileExists(atPath: store.frameURL(for: session.id).path))
    }

    @Test
    func deleteRemovesReferencingBundlesAndIgnoresUnreadableManifests() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let store = try FragmentStore(root: root)
        let session = CaptureSession(
            frontmostApp: nil,
            frameSize: PixelSize(width: 100, height: 100),
            scale: 2.0,
            windows: []
        )
        let f1 = try await store.addFragment(
            in: session,
            framePNG: Data([0x01]),
            rect: PixelRect(x: 0, y: 0, width: 20, height: 20),
            note: "one",
            window: nil,
            region: nil,
            nearbyText: [],
            cropPNG: Data([0x02])
        )
        let f2 = try await store.addFragment(
            sessionID: session.id,
            rect: PixelRect(x: 20, y: 20, width: 20, height: 20),
            note: "two",
            window: nil,
            region: nil,
            nearbyText: [],
            cropPNG: Data([0x03])
        )

        let referencingBundle = store.bundlesDirectory.appendingPathComponent("ref-f1", isDirectory: true)
        let otherBundle = store.bundlesDirectory.appendingPathComponent("ref-f2-only", isDirectory: true)
        let corruptManifestBundle = store.bundlesDirectory.appendingPathComponent("corrupt-manifest", isDirectory: true)
        let missingManifestBundle = store.bundlesDirectory.appendingPathComponent("no-manifest", isDirectory: true)
        for dir in [referencingBundle, otherBundle, corruptManifestBundle, missingManifestBundle] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try Data(#"{"schema":"markode.bundle/1","items":[{"fragmentID":"\#(f1.id.uuidString)"},{"fragmentID":"\#(f2.id.uuidString)"}]}"#.utf8)
            .write(to: referencingBundle.appendingPathComponent("manifest.json"))
        try Data(#"{"schema":"markode.bundle/1","items":[{"fragmentID":"\#(f2.id.uuidString)"}]}"#.utf8)
            .write(to: otherBundle.appendingPathComponent("manifest.json"))
        try Data("{not json".utf8)
            .write(to: corruptManifestBundle.appendingPathComponent("manifest.json"))

        try await store.delete([f1.id])

        #expect(!fm.fileExists(atPath: referencingBundle.path))
        #expect(fm.fileExists(atPath: otherBundle.path))
        #expect(fm.fileExists(atPath: corruptManifestBundle.path))
        #expect(fm.fileExists(atPath: missingManifestBundle.path))
    }

    @Test
    func storeAppliesRestrictiveFileModes() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let preExistingSessions = root.appendingPathComponent("sessions", isDirectory: true)
        try fm.createDirectory(at: preExistingSessions, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: preExistingSessions.path)

        let store = try FragmentStore(root: root)
        let session = CaptureSession(
            frontmostApp: nil,
            frameSize: PixelSize(width: 80, height: 60),
            scale: 2.0,
            windows: []
        )
        let fragment = try await store.addFragment(
            in: session,
            framePNG: Data([0x89, 0x50, 0x4E, 0x47]),
            rect: PixelRect(x: 4, y: 4, width: 20, height: 20),
            note: "check perms",
            window: nil,
            region: nil,
            nearbyText: [],
            cropPNG: Data([0x89, 0x50, 0x4E, 0x47])
        )

        let frameURL = store.frameURL(for: session.id)
        let cropURL = store.cropURL(for: fragment.id)
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)

        for folder in [
            root,
            root.appendingPathComponent("sessions", isDirectory: true),
            root.appendingPathComponent("fragments", isDirectory: true),
            root.appendingPathComponent("bundles", isDirectory: true),
            frameURL.deletingLastPathComponent(),
            cropURL.deletingLastPathComponent(),
        ] {
            #expect(try posixMode(of: folder) == 0o700)
        }

        for file in [poolURL, frameURL, cropURL] {
            #expect(try posixMode(of: file) == 0o600)
        }
    }
}
