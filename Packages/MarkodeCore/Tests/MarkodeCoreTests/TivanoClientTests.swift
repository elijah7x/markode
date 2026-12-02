import Darwin
import Foundation
import Testing
@testable import MarkodeCore

private final class FakeTivanoServer: @unchecked Sendable {
    let accountDirectory: URL
    let editionDirectory: URL
    let socketPath: String
    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var payloads: [Data] = []

    init(
        welcomeJSON: String,
        replyForRequestID: (@Sendable (String) -> String)?
    ) throws {
        let hex = String((0..<8).map { _ in "0123456789abcdef".randomElement()! })
        self.accountDirectory = URL(fileURLWithPath: "/private/tmp/mkd-\(hex)", isDirectory: true)
        self.editionDirectory = accountDirectory.appendingPathComponent("release", isDirectory: true)
        self.socketPath = editionDirectory.appendingPathComponent("control.sock", isDirectory: false).path

        let fm = FileManager.default
        try fm.createDirectory(at: editionDirectory, withIntermediateDirectories: true)
        _ = Darwin.chmod(accountDirectory.path, 0o700)
        _ = Darwin.chmod(editionDirectory.path, 0o700)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(Darwin.errno))
        }
        self.listenFD = fd

        var one: Int32 = 1
        _ = withUnsafeBytes(of: &one) { ptr in
            Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, ptr.baseAddress, socklen_t(ptr.count))
        }

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for (i, b) in bytes.enumerated() {
                rawBuf[i] = b
            }
            rawBuf[bytes.count] = 0
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, addrLen)
            }
        }
        guard bindRC == 0 else {
            let err = Darwin.errno
            _ = Darwin.close(fd)
            self.listenFD = -1
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        _ = Darwin.chmod(socketPath, 0o600)
        guard Darwin.listen(fd, 4) == 0 else {
            let err = Darwin.errno
            _ = Darwin.close(fd)
            self.listenFD = -1
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        Thread.detachNewThread { [weak self] in
            self?.serveOneConnection(
                serverFD: fd,
                welcomeJSON: welcomeJSON,
                replyForRequestID: replyForRequestID
            )
        }
    }

    func recordedPayloads() -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        return payloads
    }

    func tearDown() {
        if listenFD >= 0 {
            _ = Darwin.close(listenFD)
            listenFD = -1
        }
        try? FileManager.default.removeItem(at: accountDirectory)
    }

    private func record(_ payload: Data) {
        lock.lock()
        payloads.append(payload)
        lock.unlock()
    }

    private func serveOneConnection(
        serverFD: Int32,
        welcomeJSON: String,
        replyForRequestID: (@Sendable (String) -> String)?
    ) {
        let clientFD = Darwin.accept(serverFD, nil, nil)
        guard clientFD >= 0 else { return }
        defer { _ = Darwin.close(clientFD) }

        var one: Int32 = 1
        _ = withUnsafeBytes(of: &one) { ptr in
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, ptr.baseAddress, socklen_t(ptr.count))
        }
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        _ = withUnsafeBytes(of: &tv) { ptr in
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, ptr.baseAddress, socklen_t(ptr.count))
        }
        _ = withUnsafeBytes(of: &tv) { ptr in
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, ptr.baseAddress, socklen_t(ptr.count))
        }

        var buffer = Data()
        guard let helloPayload = Self.readOneFrame(fd: clientFD, buffer: &buffer) else { return }
        record(helloPayload)

        guard let welcomeFrame = try? TivanoWire.frame(Data(welcomeJSON.utf8)),
              Self.writeAll(fd: clientFD, data: welcomeFrame)
        else {
            return
        }

        guard let replyForRequestID else { return }
        guard let reqPayload = Self.readOneFrame(fd: clientFD, buffer: &buffer) else { return }
        record(reqPayload)

        let reqObj = (try? JSONSerialization.jsonObject(with: reqPayload)) as? [String: Any]
        let reqID = (reqObj?["id"] as? String) ?? ""
        let replyJSON = replyForRequestID(reqID)
        if let replyFrame = try? TivanoWire.frame(Data(replyJSON.utf8)) {
            _ = Self.writeAll(fd: clientFD, data: replyFrame)
        }
    }

    private static func readOneFrame(fd: Int32, buffer: inout Data) -> Data? {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            if let payload = try? TivanoWire.takeFrame(&buffer) {
                return payload
            }
            let n = chunk.withUnsafeMutableBytes { rawBuf -> Int in
                Darwin.recv(fd, rawBuf.baseAddress, rawBuf.count, 0)
            }
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
            } else if n < 0 && Darwin.errno == EINTR {
                continue
            } else {
                return nil
            }
        }
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var offset = 0
            while offset < rawBuf.count {
                let n = Darwin.send(fd, base.advanced(by: offset), rawBuf.count - offset, 0)
                if n > 0 {
                    offset += n
                } else if n < 0 && Darwin.errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }
}

@Suite(.serialized)
struct TivanoClientTests {
    @Test
    func appendDraftSuccess() async throws {
        let instanceUUID = try #require(UUID(uuidString: "12345678-1234-1234-1234-123456789ABC"))
        let threadUUID = try #require(UUID(uuidString: "87654321-4321-4321-4321-CBA987654321"))
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """

        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON) { id in
            """
            {"id":"\(id)","result":{"operation":{"_0":{"state":"ended","threadID":"\(threadUUID.uuidString)"}}}}
            """
        }
        defer { server.tearDown() }

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)
        let draft = TivanoDraft(
            text: "Please adjust the header spacing.",
            attachmentPaths: ["/tmp/overview-1.png", "/tmp/crop-1.png"]
        )

        let receipt = try await client.appendDraft(draft, to: endpoint)
        #expect(receipt == TivanoDraftReceipt(edition: .release, threadID: threadUUID))

        let payloads = server.recordedPayloads()
        #expect(payloads.count == 2)
        #expect(String(decoding: payloads[0], as: UTF8.self) == #"{"edition":"release","version":1}"#)

        let reqObj = try #require(
            try JSONSerialization.jsonObject(with: payloads[1]) as? [String: Any]
        )
        let inner = try #require(
            ((reqObj["command"] as? [String: Any])?["draftAppend"] as? [String: Any])?["_0"]
                as? [String: Any]
        )
        #expect(inner["text"] as? String == "Please adjust the header spacing.")
        #expect(inner["attachments"] as? [String] == ["/tmp/overview-1.png", "/tmp/crop-1.png"])
        #expect(inner["source"] as? String == "Markode")
        #expect(inner["activate"] as? Bool == true)
        let ticket = try #require(inner["ticket"] as? [String: Any])
        #expect(ticket["instance"] as? String == instanceUUID.uuidString)
    }

    @Test
    func unsupportedWhenDraftAppendMethodMissing() async throws {
        let instanceUUID = UUID()
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info"],"version":1}}}}
        """
        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON, replyForRequestID: nil)
        defer { server.tearDown() }

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)
        let draft = TivanoDraft(text: "Hi", attachmentPaths: [])

        await #expect(throws: TivanoClientError.unsupported(.release)) {
            _ = try await client.appendDraft(draft, to: endpoint)
        }
    }

    @Test
    func errorReplyThrowsRejected() async throws {
        let instanceUUID = UUID()
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """
        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON) { id in
            #"{"error":{"code":"notFound"},"id":"\#(id)"}"#
        }
        defer { server.tearDown() }

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)
        let draft = TivanoDraft(text: "Hi", attachmentPaths: [])

        await #expect(throws: TivanoClientError.rejected(TivanoFailure(code: "notFound"))) {
            _ = try await client.appendDraft(draft, to: endpoint)
        }
    }

    @Test
    func operationFailureKeepsCodeAndDetail() async throws {
        let instanceUUID = UUID()
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """
        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON) { id in
            """
            {"id":"\(id)","result":{"operation":{"_0":{"state":"failed","error":{"code":"bounds","detail":"attachment_room=3"}}}}}
            """
        }
        defer { server.tearDown() }

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)
        let draft = TivanoDraft(text: "Hi", attachmentPaths: [])

        do {
            _ = try await client.appendDraft(draft, to: endpoint)
            Issue.record("Expected appendDraft to throw")
        } catch let error as TivanoClientError {
            #expect(
                error == .rejected(TivanoFailure(code: "bounds", detail: "attachment_room=3"))
            )
            if case .rejected(let failure) = error {
                #expect(failure.attachmentRoom == 3)
            }
        }
    }

    @Test
    func failedStateWithoutErrorIsFailed() async throws {
        let instanceUUID = UUID()
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """
        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON) { id in
            """
            {"id":"\(id)","result":{"operation":{"_0":{"state":"failed"}}}}
            """
        }
        defer { server.tearDown() }

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)
        let draft = TivanoDraft(text: "Hi", attachmentPaths: [])

        await #expect(throws: TivanoClientError.rejected(TivanoFailure(code: "failed"))) {
            _ = try await client.appendDraft(draft, to: endpoint)
        }
    }

    @Test
    func unknownStateIsUnconfirmed() async throws {
        let instanceUUID = UUID()
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """
        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON) { id in
            """
            {"id":"\(id)","result":{"operation":{"_0":{"state":"unknown"}}}}
            """
        }
        defer { server.tearDown() }

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)
        let draft = TivanoDraft(text: "Hi", attachmentPaths: [])

        await #expect(
            throws: TivanoClientError.rejected(
                TivanoFailure(code: "unconfirmed", detail: "unknown")
            )
        ) {
            _ = try await client.appendDraft(draft, to: endpoint)
        }
    }

    @Test
    func missingSocketFolderThrowsNotRunning() async {
        let missingPath = "/private/tmp/mkd-missing-\(UUID().uuidString.prefix(8))/release/control.sock"
        let endpoint = TivanoEndpoint(edition: .release, socketPath: missingPath)
        let client = TivanoClient(timeout: 5)

        await #expect(throws: TivanoClientError.notRunning) {
            _ = try await client.probe(endpoint)
        }
    }

    @Test
    func permissiveAccountFolderThrowsEndpointPermission() async throws {
        let instanceUUID = UUID()
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """
        let server = try FakeTivanoServer(welcomeJSON: welcomeJSON, replyForRequestID: nil)
        defer { server.tearDown() }

        _ = Darwin.chmod(server.accountDirectory.path, 0o755)

        let client = TivanoClient(timeout: 5)
        let endpoint = TivanoEndpoint(edition: .release, socketPath: server.socketPath)

        await #expect(throws: TivanoClientError.transport("endpoint_permission")) {
            _ = try await client.probe(endpoint)
        }
    }
}
