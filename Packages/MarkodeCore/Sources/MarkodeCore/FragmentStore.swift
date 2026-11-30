import Foundation

public struct PoolSnapshot: Codable, Equatable, Sendable {
    public static let currentSchema: Int = 1
    public static let empty = PoolSnapshot(
        schema: currentSchema,
        nextNumber: 1,
        sessions: [],
        fragments: []
    )

    public var schema: Int
    public var nextNumber: Int
    public var sessions: [CaptureSession]
    public var fragments: [Fragment]

    public init(
        schema: Int,
        nextNumber: Int,
        sessions: [CaptureSession],
        fragments: [Fragment]
    ) {
        self.schema = schema
        self.nextNumber = nextNumber
        self.sessions = sessions
        self.fragments = fragments
    }

    public func session(_ id: UUID) -> CaptureSession? {
        sessions.first { $0.id == id }
    }

    public func fragments(withStatus status: FragmentStatus) -> [Fragment] {
        fragments.filter { $0.status == status }
    }
}

public enum FragmentStoreError: Error, Equatable, Sendable {
    case unknownSession(UUID)
    case unknownFragment(UUID)
    case io(String)
}

public actor FragmentStore {
    public nonisolated let root: URL
    private var pool: PoolSnapshot

    /// ~/Library/Application Support/Markode (FileManager's .applicationSupportDirectory + "Markode").
    public static func defaultRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Markode", isDirectory: true)
    }

    /// Creates root, root/sessions, root/fragments and root/bundles when missing, then loads
    /// root/pool.json. Missing file → PoolSnapshot.empty. A file that cannot be decoded is renamed
    /// to pool.corrupt-<unix seconds>.json (never deleted) and the store starts empty.
    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        let directories = [
            root,
            root.appendingPathComponent("sessions", isDirectory: true),
            root.appendingPathComponent("fragments", isDirectory: true),
            root.appendingPathComponent("bundles", isDirectory: true),
        ]
        for directory in directories {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
        }

        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        if !fm.fileExists(atPath: poolURL.path) {
            self.pool = .empty
            return
        }

        let data: Data
        do {
            data = try Data(contentsOf: poolURL)
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(PoolSnapshot.self, from: data) {
            self.pool = decoded
        } else {
            let seconds = Int(Date().timeIntervalSince1970)
            var corruptURL = root.appendingPathComponent(
                "pool.corrupt-\(seconds).json",
                isDirectory: false
            )
            if fm.fileExists(atPath: corruptURL.path) {
                let suffix = String(UUID().uuidString.lowercased().prefix(6))
                corruptURL = root.appendingPathComponent(
                    "pool.corrupt-\(seconds)-\(suffix).json",
                    isDirectory: false
                )
            }
            do {
                try fm.moveItem(at: poolURL, to: corruptURL)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
            self.pool = .empty
        }
    }

    public func snapshot() -> PoolSnapshot {
        pool
    }

    /// Writes framePNG to frameURL(for: session.id), appends the session and saves.
    /// No-op when a session with this id is already stored.
    public func addSession(_ session: CaptureSession, framePNG: Data) throws {
        if pool.sessions.contains(where: { $0.id == session.id }) {
            return
        }
        let targetURL = frameURL(for: session.id)
        try Self.writeFileAtomically(framePNG, to: targetURL)
        pool.sessions.append(session)
        try savePool()
    }

    /// Throws .unknownSession when sessionID is not stored. Writes cropPNG to cropURL(for: newID),
    /// assigns number = nextNumber (then nextNumber += 1) and status .staged, saves, returns it.
    public func addFragment(
        sessionID: UUID,
        rect: PixelRect,
        note: String,
        window: WindowContext?,
        region: RegionHint?,
        nearbyText: [String],
        cropPNG: Data,
        createdAt: Date = Date()
    ) throws -> Fragment {
        guard pool.sessions.contains(where: { $0.id == sessionID }) else {
            throw FragmentStoreError.unknownSession(sessionID)
        }
        let newID = UUID()
        let targetURL = cropURL(for: newID)
        try Self.writeFileAtomically(cropPNG, to: targetURL)

        let assignedNumber = pool.nextNumber
        pool.nextNumber += 1
        let fragment = Fragment(
            id: newID,
            sessionID: sessionID,
            number: assignedNumber,
            createdAt: createdAt,
            rect: rect,
            note: note,
            window: window,
            region: region,
            nearbyText: nearbyText,
            status: .staged,
            deliveredAt: nil
        )
        pool.fragments.append(fragment)
        try savePool()
        return fragment
    }

    /// Throws .unknownFragment.
    public func updateNote(_ id: UUID, note: String) throws {
        guard let index = pool.fragments.firstIndex(where: { $0.id == id }) else {
            throw FragmentStoreError.unknownFragment(id)
        }
        pool.fragments[index].note = note
        try savePool()
    }

    /// .delivered sets deliveredAt = date; .staged clears deliveredAt. Unknown ids are ignored.
    public func setStatus(
        _ ids: [UUID],
        to status: FragmentStatus,
        at date: Date = Date()
    ) throws {
        let idSet = Set(ids)
        for index in pool.fragments.indices where idSet.contains(pool.fragments[index].id) {
            pool.fragments[index].status = status
            pool.fragments[index].deliveredAt = (status == .delivered) ? date : nil
        }
        try savePool()
    }

    /// Removes the fragments and their fragments/<id>/ folders, then every session left without
    /// fragments together with its sessions/<id>/ folder. Unknown ids are ignored.
    public func delete(_ ids: [UUID]) throws {
        let idSet = Set(ids)
        let removedFragments = pool.fragments.filter { idSet.contains($0.id) }
        guard !removedFragments.isEmpty else {
            return
        }

        pool.fragments.removeAll { idSet.contains($0.id) }
        let remainingSessionIDs = Set(pool.fragments.map(\.sessionID))
        let removedSessions = pool.sessions.filter { !remainingSessionIDs.contains($0.id) }
        pool.sessions.removeAll { !remainingSessionIDs.contains($0.id) }

        try savePool()

        let fm = FileManager.default
        for fragment in removedFragments {
            let folder = cropURL(for: fragment.id).deletingLastPathComponent()
            if fm.fileExists(atPath: folder.path) {
                do {
                    try fm.removeItem(at: folder)
                } catch {
                    throw FragmentStoreError.io(String(describing: error))
                }
            }
        }
        for session in removedSessions {
            let folder = frameURL(for: session.id).deletingLastPathComponent()
            if fm.fileExists(atPath: folder.path) {
                do {
                    try fm.removeItem(at: folder)
                } catch {
                    throw FragmentStoreError.io(String(describing: error))
                }
            }
        }
    }

    public nonisolated func frameURL(for sessionID: UUID) -> URL {
        root
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
            .appendingPathComponent("frame.png", isDirectory: false)
    }

    public nonisolated func cropURL(for fragmentID: UUID) -> URL {
        root
            .appendingPathComponent("fragments", isDirectory: true)
            .appendingPathComponent(fragmentID.uuidString, isDirectory: true)
            .appendingPathComponent("crop.png", isDirectory: false)
    }

    public nonisolated var bundlesDirectory: URL {
        root.appendingPathComponent("bundles", isDirectory: true)
    }

    private func savePool() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        do {
            let data = try encoder.encode(pool)
            try data.write(to: poolURL, options: .atomic)
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }
    }

    private static func writeFileAtomically(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }
    }
}
