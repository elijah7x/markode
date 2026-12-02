import Darwin
import Foundation

public enum TivanoClientError: Error, Equatable, Sendable {
    /// No socket file, or the connection was refused.
    case notRunning
    /// Handshake succeeded, but the welcome does not advertise draftAppend.
    case unsupported(TivanoEdition)
    /// Tivano answered with an error (or a failed outcome).
    case rejected(TivanoFailure)
    /// Reason identifiers: endpoint_permission, peer_mismatch, path_too_long, timeout, closed,
    /// mismatched_response, malformed, frame_too_large, connect_errno_<n>, send_errno_<n>, recv_errno_<n>.
    case transport(String)
}

public struct TivanoEndpoint: Hashable, Sendable {
    public var edition: TivanoEdition
    public var socketPath: String

    public init(edition: TivanoEdition, socketPath: String) {
        self.edition = edition
        self.socketPath = socketPath
    }

    /// /private/tmp/tivano-control-<getuid()>/<edition.rawValue>/control.sock
    public static func standard(_ edition: TivanoEdition) -> TivanoEndpoint {
        let uid = Darwin.getuid()
        return TivanoEndpoint(
            edition: edition,
            socketPath: "/private/tmp/tivano-control-\(uid)/\(edition.rawValue)/control.sock"
        )
    }
}

public struct TivanoConnection: Equatable, Sendable {
    public var endpoint: TivanoEndpoint
    public var welcome: TivanoWelcome
}

public struct TivanoDraftReceipt: Equatable, Sendable {
    public var edition: TivanoEdition
    public var threadID: UUID?
}

public struct TivanoClient: Sendable {
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 10) {
        self.timeout = timeout
    }

    /// Connects and handshakes; returns the welcome.
    public func probe(_ endpoint: TivanoEndpoint) async throws -> TivanoWelcome {
        let timeout = self.timeout
        return try await runBlocking {
            let socket = try TivanoSocket.connect(path: endpoint.socketPath, timeout: timeout)
            defer { socket.close() }
            return try Self.handshake(socket: socket, edition: endpoint.edition)
        }
    }

    /// Probes each endpoint in order and returns those that answered. Never throws.
    public func discover(
        _ endpoints: [TivanoEndpoint] = TivanoEdition.allCases.map { TivanoEndpoint.standard($0) }
    ) async -> [TivanoConnection] {
        var connections: [TivanoConnection] = []
        for endpoint in endpoints {
            if let welcome = try? await probe(endpoint) {
                connections.append(TivanoConnection(endpoint: endpoint, welcome: welcome))
            }
        }
        return connections
    }

    /// Connects, handshakes, throws .unsupported unless the welcome advertises draftAppend, sends
    /// one draftAppend request with a fresh ticket, reads one response, returns the receipt.
    public func appendDraft(
        _ draft: TivanoDraft,
        to endpoint: TivanoEndpoint
    ) async throws -> TivanoDraftReceipt {
        let timeout = self.timeout
        return try await runBlocking {
            let socket = try TivanoSocket.connect(path: endpoint.socketPath, timeout: timeout)
            defer { socket.close() }

            let welcome = try Self.handshake(socket: socket, edition: endpoint.edition)
            guard welcome.supportsDraftAppend else {
                throw TivanoClientError.unsupported(endpoint.edition)
            }

            let maxText = welcome.maxText ?? 65_536
            if draft.text.utf8.count > maxText {
                throw TivanoClientError.rejected(
                    TivanoFailure(code: "bounds", detail: "client_text_limit")
                )
            }

            let requestID = UUID()
            let requestPayload = try TivanoWire.encodeDraftAppendRequest(
                id: requestID,
                instance: welcome.instance,
                draft: draft,
                ticketID: UUID(),
                issuedAt: Date()
            )
            let requestFrame = try TivanoWire.frame(requestPayload)
            try socket.send(requestFrame)

            let replyPayload = try socket.receiveFrame()
            let response = try TivanoWire.decodeResponse(replyPayload)

            if let replyID = response.id, replyID != requestID {
                throw TivanoClientError.transport("mismatched_response")
            }
            if let failure = response.error {
                throw TivanoClientError.rejected(failure)
            }
            guard case .operation(let outcome) = response.result else {
                throw TivanoClientError.transport("malformed")
            }
            if let outcomeError = outcome.error {
                throw TivanoClientError.rejected(outcomeError)
            }
            if outcome.state == "failed" {
                throw TivanoClientError.rejected(TivanoFailure(code: "failed"))
            }
            // Tivano answers a ticket more than 30 s off its clock with state "unknown" and leaves the draft untouched, so only "ended" confirms the append.
            guard outcome.state == "ended" else {
                throw TivanoClientError.rejected(
                    TivanoFailure(code: "unconfirmed", detail: outcome.state)
                )
            }

            return TivanoDraftReceipt(edition: endpoint.edition, threadID: outcome.threadID)
        }
    }

    private func runBlocking<T: Sendable>(
        _ body: @Sendable @escaping () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try body()
                    continuation.resume(returning: result)
                } catch let clientError as TivanoClientError {
                    continuation.resume(throwing: clientError)
                } catch TivanoWireError.frameTooLarge {
                    continuation.resume(throwing: TivanoClientError.transport("frame_too_large"))
                } catch {
                    continuation.resume(throwing: TivanoClientError.transport("malformed"))
                }
            }
        }
    }

    private static func handshake(
        socket: TivanoSocket,
        edition: TivanoEdition
    ) throws -> TivanoWelcome {
        let helloPayload = try TivanoWire.encodeHello(edition: edition)
        let helloFrame = try TivanoWire.frame(helloPayload)
        try socket.send(helloFrame)
        let replyPayload = try socket.receiveFrame()
        let response = try TivanoWire.decodeResponse(replyPayload)
        if let failure = response.error {
            throw TivanoClientError.rejected(failure)
        }
        guard case .welcome(let welcome) = response.result else {
            throw TivanoClientError.transport("malformed")
        }
        return welcome
    }
}
