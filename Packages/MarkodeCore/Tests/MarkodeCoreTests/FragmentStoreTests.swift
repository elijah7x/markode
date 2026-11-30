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
}
