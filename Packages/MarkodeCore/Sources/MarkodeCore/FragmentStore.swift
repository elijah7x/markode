import Darwin
import Foundation

/// Migration note: `Fragment.annotations` is strictly additive under schema `1`;
/// downgrading to an older version that writes `pool.json` will drop `annotations`.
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

public enum FragmentStoreError: Error, LocalizedError, Equatable, Sendable {
    case unknownSession(UUID)
    case unknownFragment(UUID)
    case newerSchema
    case io(String)

    public var errorDescription: String? {
        switch self {
        case let .unknownSession(id):
            return "Capture session \(id.uuidString) was not found."
        case let .unknownFragment(id):
            return "Marked item \(id.uuidString) was not found."
        case .newerSchema:
            return "This data folder was created by a newer version of Markode (newer than schema \(PoolSnapshot.currentSchema)). Update Markode to open it."
        case let .io(message):
            return message
        }
    }
}

public struct PruneSummary: Equatable, Sendable {
    public var fragments: Int
    public var bundles: Int

    public init(fragments: Int, bundles: Int) {
        self.fragments = fragments
        self.bundles = bundles
    }
}

enum StoreFileIO {
    static let directoryPermissions = 0o700
    static let filePermissions = 0o600

    static func ensureDirectory(at url: URL, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: directoryPermissions]
        )
        try fileManager.setAttributes(
            [.posixPermissions: directoryPermissions],
            ofItemAtPath: url.path
        )
    }

    static func setFilePermissions(at url: URL, fileManager: FileManager = .default) throws {
        try fileManager.setAttributes(
            [.posixPermissions: filePermissions],
            ofItemAtPath: url.path
        )
    }

    /// Writes `data` atomically via a `0600` temp file in the destination folder.
    static func writeFileAtomically(
        _ data: Data,
        to url: URL,
        ensureParentDirectory: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        let folder = url.deletingLastPathComponent()
        if ensureParentDirectory {
            try ensureDirectory(at: folder, fileManager: fileManager)
        }

        let tempURL = folder.appendingPathComponent(
            ".\(url.lastPathComponent).tmp-\(UUID().uuidString)",
            isDirectory: false
        )
        let fd = tempURL.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else {
                errno = EINVAL
                return -1
            }
            return Darwin.open(
                path,
                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
                mode_t(filePermissions)
            )
        }
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var closed = false
        do {
            try data.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else { return }
                var offset = 0
                var remaining = rawBuffer.count
                while remaining > 0 {
                    let written = Darwin.write(fd, baseAddress.advanced(by: offset), remaining)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    offset += written
                    remaining -= written
                }
            }
            if Darwin.fchmod(fd, mode_t(filePermissions)) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            closed = true
            if Darwin.close(fd) != 0, errno != EINTR {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let renameResult = tempURL.withUnsafeFileSystemRepresentation { src in
                url.withUnsafeFileSystemRepresentation { dst -> Int32 in
                    guard let src, let dst else {
                        errno = EINVAL
                        return -1
                    }
                    return Darwin.rename(src, dst)
                }
            }
            if renameResult != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            if !closed {
                _ = Darwin.close(fd)
            }
            tempURL.withUnsafeFileSystemRepresentation { path in
                if let path { _ = Darwin.unlink(path) }
            }
            throw error
        }
    }
}

private struct PoolSchemaHeader: Decodable {
    var schema: Int
}

private struct BundleManifestReference: Decodable {
    struct Item: Decodable {
        var fragmentID: UUID
    }

    var items: [Item]
}

public actor FragmentStore {
    public nonisolated let root: URL
    public nonisolated let didRecoverFromCorruption: Bool
    private let poolEncoder: JSONEncoder
    private var pool: PoolSnapshot

    /// ~/Library/Application Support/Markode (FileManager's .applicationSupportDirectory + "Markode").
    public static func defaultRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Markode", isDirectory: true)
    }

    /// Creates root, root/sessions, root/fragments and root/bundles with 0700 when missing (and
    /// sets existing ones to 0700), then loads root/pool.json. Refuses schemas newer than
    /// `PoolSnapshot.currentSchema` without touching files. Missing file → `PoolSnapshot.empty`.
    /// Corrupt files are renamed to `pool.corrupt-<seconds>.json`, `sessions/` and `fragments/`
    /// are moved under `recovered-<seconds>/`, and the store starts empty.
    public init(root: URL) throws {
        self.root = root
        let encoder = Self.makePoolEncoder()

        let fm = FileManager.default
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)

        // Check schema before creating or modifying any folders or files.
        var existingPoolData: Data?
        if fm.fileExists(atPath: poolURL.path) {
            let data: Data
            do {
                data = try Data(contentsOf: poolURL)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
            if let header = try? JSONDecoder().decode(PoolSchemaHeader.self, from: data),
               header.schema > PoolSnapshot.currentSchema
            {
                throw FragmentStoreError.newerSchema
            }
            existingPoolData = data
        }

        let sessionsDirectory = root.appendingPathComponent("sessions", isDirectory: true)
        let fragmentsDirectory = root.appendingPathComponent("fragments", isDirectory: true)
        let bundlesDirectory = root.appendingPathComponent("bundles", isDirectory: true)
        for directory in [root, sessionsDirectory, fragmentsDirectory, bundlesDirectory] {
            do {
                try StoreFileIO.ensureDirectory(at: directory, fileManager: fm)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
        }

        guard let data = existingPoolData else {
            self.poolEncoder = encoder
            self.pool = .empty
            self.didRecoverFromCorruption = false
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if var decoded = try? decoder.decode(PoolSnapshot.self, from: data) {
            var strippedAnyTitle = false
            for sessionIndex in decoded.sessions.indices {
                for windowIndex in decoded.sessions[sessionIndex].windows.indices {
                    if decoded.sessions[sessionIndex].windows[windowIndex].title != nil {
                        decoded.sessions[sessionIndex].windows[windowIndex].title = nil
                        strippedAnyTitle = true
                    }
                }
            }
            if strippedAnyTitle {
                try Self.writePool(decoded, to: poolURL, encoder: encoder)
            }
            self.poolEncoder = encoder
            self.pool = decoded
            self.didRecoverFromCorruption = false
            return
        }

        let seconds = Int(Date().timeIntervalSince1970)
        var suffix = "\(seconds)"
        var corruptURL = root.appendingPathComponent(
            "pool.corrupt-\(suffix).json",
            isDirectory: false
        )
        var recoveredURL = root.appendingPathComponent(
            "recovered-\(suffix)",
            isDirectory: true
        )
        if fm.fileExists(atPath: corruptURL.path) || fm.fileExists(atPath: recoveredURL.path) {
            let token = String(UUID().uuidString.lowercased().prefix(6))
            suffix = "\(seconds)-\(token)"
            corruptURL = root.appendingPathComponent(
                "pool.corrupt-\(suffix).json",
                isDirectory: false
            )
            recoveredURL = root.appendingPathComponent(
                "recovered-\(suffix)",
                isDirectory: true
            )
        }
        do {
            // pool.json moves last: if anything before it fails, the damaged file is still there and
            // the next launch recovers again instead of seeing an empty library.
            try StoreFileIO.ensureDirectory(at: recoveredURL, fileManager: fm)
            try fm.moveItem(
                at: sessionsDirectory,
                to: recoveredURL.appendingPathComponent("sessions", isDirectory: true)
            )
            try fm.moveItem(
                at: fragmentsDirectory,
                to: recoveredURL.appendingPathComponent("fragments", isDirectory: true)
            )
            try StoreFileIO.ensureDirectory(at: sessionsDirectory, fileManager: fm)
            try StoreFileIO.ensureDirectory(at: fragmentsDirectory, fileManager: fm)
            // Retention counts from the recovery, not from when the pool was first written.
            let recoveredAt = Date()
            try fm.setAttributes(
                [.creationDate: recoveredAt, .modificationDate: recoveredAt],
                ofItemAtPath: poolURL.path
            )
            try? StoreFileIO.setFilePermissions(at: poolURL, fileManager: fm)
            try fm.moveItem(at: poolURL, to: corruptURL)
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }
        self.poolEncoder = encoder
        self.pool = .empty
        self.didRecoverFromCorruption = true
    }

    public func snapshot() -> PoolSnapshot {
        pool
    }

    /// Writes framePNG to frameURL(for: session.id), appends the session (without window titles)
    /// and saves. No-op when a session with this id is already stored.
    public func addSession(_ session: CaptureSession, framePNG: Data) throws {
        if pool.sessions.contains(where: { $0.id == session.id }) {
            return
        }
        let targetURL = frameURL(for: session.id)
        try Self.writeFileAtomically(framePNG, to: targetURL)
        pool.sessions.append(session.strippingWindowTitles())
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
        annotations: [FragmentAnnotation] = [],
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
            deliveredAt: nil,
            annotations: annotations.isEmpty ? nil : annotations
        )
        pool.fragments.append(fragment)
        try savePool()
        return fragment
    }

    /// Stores `session` (writing `framePNG`, stripping window titles) unless it is already stored,
    /// then adds the fragment as `addFragment(sessionID:...)` does, all in one actor turn: a prune
    /// or delete running meanwhile never sees the new session without its fragment and
    /// garbage-collects it. A failure restores the pool and removes the files written for this call.
    public func addFragment(
        in session: CaptureSession,
        framePNG: Data,
        rect: PixelRect,
        note: String,
        window: WindowContext?,
        region: RegionHint?,
        nearbyText: [String],
        cropPNG: Data,
        annotations: [FragmentAnnotation] = [],
        createdAt: Date = Date()
    ) throws -> Fragment {
        let previous = pool
        let isNewSession = !pool.sessions.contains { $0.id == session.id }
        if isNewSession {
            try Self.writeFileAtomically(framePNG, to: frameURL(for: session.id))
            pool.sessions.append(session.strippingWindowTitles())
        }
        do {
            return try addFragment(
                sessionID: session.id,
                rect: rect,
                note: note,
                window: window,
                region: region,
                nearbyText: nearbyText,
                cropPNG: cropPNG,
                annotations: annotations,
                createdAt: createdAt
            )
        } catch {
            // Restore the pool (session, fragment and number) and drop the files written for it,
            // so a later save cannot persist a half-added mark.
            let previousIDs = Set(previous.fragments.map(\.id))
            for fragment in pool.fragments where !previousIDs.contains(fragment.id) {
                try? FileManager.default.removeItem(at: cropURL(for: fragment.id).deletingLastPathComponent())
            }
            pool = previous
            if isNewSession {
                try? FileManager.default.removeItem(at: frameURL(for: session.id).deletingLastPathComponent())
            }
            throw error
        }
    }

    /// Throws .unknownFragment.
    public func updateNote(_ id: UUID, note: String) throws {
        guard let index = pool.fragments.firstIndex(where: { $0.id == id }) else {
            throw FragmentStoreError.unknownFragment(id)
        }
        pool.fragments[index].note = note
        try savePool()
    }

    /// Sets the fragment's `nearbyText` and saves `pool.json`. Throws `.unknownFragment` when `id`
    /// is not stored.
    public func updateNearbyText(_ id: UUID, lines: [String]) throws {
        guard let index = pool.fragments.firstIndex(where: { $0.id == id }) else {
            throw FragmentStoreError.unknownFragment(id)
        }
        pool.fragments[index].nearbyText = lines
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

    /// Removes the fragments and their fragments/<id>/ folders, every session left without
    /// fragments together with its sessions/<id>/ folder, and any bundle folder whose manifest
    /// references a deleted fragment. Unknown ids are ignored.
    public func delete(_ ids: [UUID]) throws {
        let idSet = Set(ids)
        let removedFragments = pool.fragments.filter { idSet.contains($0.id) }
        guard !removedFragments.isEmpty else {
            return
        }

        let previousPool = pool
        pool.fragments.removeAll { idSet.contains($0.id) }
        let remainingSessionIDs = Set(pool.fragments.map(\.sessionID))
        let removedSessions = pool.sessions.filter { !remainingSessionIDs.contains($0.id) }
        pool.sessions.removeAll { !remainingSessionIDs.contains($0.id) }

        do {
            try savePool()
        } catch {
            pool = previousPool
            throw error
        }

        let fm = FileManager.default
        var firstError: Error?
        func record(_ error: Error) {
            if firstError == nil {
                firstError = (error as? FragmentStoreError)
                    ?? FragmentStoreError.io(String(describing: error))
            }
        }

        for fragment in removedFragments {
            let folder = cropURL(for: fragment.id).deletingLastPathComponent()
            if fm.fileExists(atPath: folder.path) {
                do {
                    try fm.removeItem(at: folder)
                } catch {
                    record(error)
                }
            }
        }
        for session in removedSessions {
            let folder = frameURL(for: session.id).deletingLastPathComponent()
            if fm.fileExists(atPath: folder.path) {
                do {
                    try fm.removeItem(at: folder)
                } catch {
                    record(error)
                }
            }
        }

        let deletedFragmentIDs = Set(removedFragments.map(\.id))
        do {
            let manifestDecoder = JSONDecoder()
            for folder in try listBundleFolders() {
                let manifestURL = folder.url.appendingPathComponent("manifest.json", isDirectory: false)
                guard let data = try? Data(contentsOf: manifestURL),
                      let manifest = try? manifestDecoder.decode(BundleManifestReference.self, from: data),
                      manifest.items.contains(where: { deletedFragmentIDs.contains($0.fragmentID) })
                else {
                    continue
                }
                do {
                    try fm.removeItem(at: folder.url)
                } catch {
                    record(error)
                }
            }
        } catch {
            record(error)
        }

        if let firstError {
            throw firstError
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

    /// Deletes staged fragments whose `createdAt` is earlier than `cutoff`, delivered fragments
    /// whose `deliveredAt` (falling back to `createdAt`) is earlier than `cutoff` (along with any
    /// sessions left empty), bundle folders under `bundles/` older than `cutoff`, and `recovered-*`
    /// folders and `pool.corrupt-*.json` files under `root` older than `cutoff`.
    public func prune(before cutoff: Date) throws -> PruneSummary {
        let expiredIDs = pool.fragments.compactMap { fragment -> UUID? in
            let timestamp: Date
            switch fragment.status {
            case .staged:
                timestamp = fragment.createdAt
            case .delivered:
                timestamp = fragment.deliveredAt ?? fragment.createdAt
            }
            return timestamp < cutoff ? fragment.id : nil
        }
        if !expiredIDs.isEmpty {
            try delete(expiredIDs)
        }

        let fm = FileManager.default
        var removedBundles = 0
        for folder in try listBundleFolders() {
            guard let date = folder.creationDate ?? folder.modificationDate,
                  date < cutoff
            else {
                continue
            }
            do {
                try fm.removeItem(at: folder.url)
                removedBundles += 1
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
        }

        let rootKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .creationDateKey,
            .contentModificationDateKey,
        ]
        let rootEntries: [URL]
        do {
            rootEntries = try fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: Array(rootKeys),
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }

        for entryURL in rootEntries {
            let name = entryURL.lastPathComponent
            let isRecoveredFolder = name.hasPrefix("recovered-")
            let isCorruptPool = name.hasPrefix("pool.corrupt-") && name.hasSuffix(".json")
            guard isRecoveredFolder || isCorruptPool else {
                continue
            }
            let values: URLResourceValues
            do {
                values = try entryURL.resourceValues(forKeys: rootKeys)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
            if isRecoveredFolder, values.isDirectory != true {
                continue
            }
            if isCorruptPool, values.isDirectory == true {
                continue
            }
            guard let date = values.creationDate ?? values.contentModificationDate,
                  date < cutoff
            else {
                continue
            }
            do {
                try fm.removeItem(at: entryURL)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
        }

        return PruneSummary(fragments: expiredIDs.count, bundles: removedBundles)
    }

    /// Deletes every bundle folder directly under `bundles/`, leaving hidden entries and
    /// non-directory files alone, and returns how many folders were removed.
    public func deleteAllBundles() throws -> Int {
        let fm = FileManager.default
        let folders = try listBundleFolders()
        for folder in folders {
            do {
                try fm.removeItem(at: folder.url)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
        }
        return folders.count
    }

    private struct BundleFolderEntry {
        var url: URL
        var creationDate: Date?
        var modificationDate: Date?
    }

    private func listBundleFolders() throws -> [BundleFolderEntry] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundlesDirectory.path) else {
            return []
        }
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .creationDateKey,
            .contentModificationDateKey,
        ]
        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(
                at: bundlesDirectory,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }

        var entries: [BundleFolderEntry] = []
        for url in urls {
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: keys)
            } catch {
                throw FragmentStoreError.io(String(describing: error))
            }
            guard values.isDirectory == true else {
                continue
            }
            entries.append(
                BundleFolderEntry(
                    url: url,
                    creationDate: values.creationDate,
                    modificationDate: values.contentModificationDate
                )
            )
        }
        return entries
    }

    private static func makePoolEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func writePool(
        _ snapshot: PoolSnapshot,
        to url: URL,
        encoder: JSONEncoder
    ) throws {
        do {
            let data = try encoder.encode(snapshot)
            try StoreFileIO.writeFileAtomically(
                data,
                to: url,
                ensureParentDirectory: false
            )
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }
    }

    private func savePool() throws {
        let poolURL = root.appendingPathComponent("pool.json", isDirectory: false)
        try Self.writePool(pool, to: poolURL, encoder: poolEncoder)
    }

    private static func writeFileAtomically(_ data: Data, to url: URL) throws {
        do {
            try StoreFileIO.writeFileAtomically(data, to: url)
        } catch {
            throw FragmentStoreError.io(String(describing: error))
        }
    }
}
