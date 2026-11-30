import Foundation

public enum TivanoEdition: String, Codable, Sendable, CaseIterable {
    case release, preview, dev

    public var displayName: String {
        switch self {
        case .release: return "Tivano"
        case .preview: return "Tivano Preview"
        case .dev: return "Tivano Dev"
        }
    }
}

public struct TivanoWelcome: Decodable, Equatable, Sendable {
    public var version: Int
    public var edition: TivanoEdition
    public var instance: UUID
    public var methods: [String]
    public var maxText: Int?
    public var maxDraftAttachments: Int?

    public var supportsDraftAppend: Bool {
        methods.contains(TivanoWire.draftAppendMethod)
    }
}

public struct TivanoFailure: Error, Decodable, Equatable, Sendable {
    public var code: String
    public var detail: String?

    public init(code: String, detail: String? = nil) {
        self.code = code
        self.detail = detail
    }

    /// The free attachment slots Tivano reports when the draft cannot take every image
    /// (`bounds` with detail `attachment_room=<n>`); nil for any other failure.
    public var attachmentRoom: Int? {
        let prefix = "attachment_room="
        guard code == "bounds", let detail, detail.hasPrefix(prefix),
              let room = Int(detail.dropFirst(prefix.count)), room >= 0 else { return nil }
        return room
    }
}

public struct TivanoOutcome: Decodable, Equatable, Sendable {
    public var state: String
    public var threadID: UUID?
    public var error: TivanoFailure?
}

public enum TivanoResult: Equatable, Sendable {
    case welcome(TivanoWelcome)
    case info(TivanoWelcome)
    case operation(TivanoOutcome)
    /// Any other result key, not parsed.
    case other(String)
}

public struct TivanoResponse: Equatable, Sendable {
    public var id: UUID?
    public var result: TivanoResult?
    public var error: TivanoFailure?
}

public struct TivanoDraft: Equatable, Sendable {
    public var text: String
    /// Absolute image paths, in attachment order.
    public var attachmentPaths: [String]
    /// nil: the chat selected in Tivano's front window.
    public var threadID: UUID?
    /// Bring Tivano to the front and focus the composer.
    public var activate: Bool
    /// Client name Tivano may show to the user.
    public var source: String

    public init(
        text: String,
        attachmentPaths: [String],
        threadID: UUID? = nil,
        activate: Bool = true,
        source: String = "Markode"
    ) {
        self.text = text
        self.attachmentPaths = attachmentPaths
        self.threadID = threadID
        self.activate = activate
        self.source = source
    }
}

public enum TivanoWireError: Error, Equatable, Sendable {
    case emptyFrame
    case frameTooLarge(Int)
    case malformed(String)
}

private struct WireHello: Encodable {
    var edition: TivanoEdition
    var version: Int
}

private struct WireTicket: Encodable {
    var id: UUID
    var instance: UUID
    var issuedAtMilliseconds: Int64
}

private struct WireDraftAppendPayload: Encodable {
    var activate: Bool
    var attachments: [String]
    var source: String
    var text: String
    var threadID: UUID?
    var ticket: WireTicket
}

private enum WireCommand: Encodable {
    case info
    case draftAppend(WireDraftAppendPayload)

    private enum CodingKeys: String, CodingKey {
        case info
        case draftAppend
    }

    private enum AssociatedKeys: String, CodingKey {
        case _0
    }

    private enum EmptyKeys: CodingKey {}

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .info:
            _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .info)
        case .draftAppend(let payload):
            var nested = container.nestedContainer(keyedBy: AssociatedKeys.self, forKey: .draftAppend)
            try nested.encode(payload, forKey: ._0)
        }
    }
}

private struct WireRequest: Encodable {
    var command: WireCommand
    var id: UUID
    var instance: UUID
}

private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = "\(intValue)"
        self.intValue = intValue
    }
}

private struct DecodedResponseEnvelope: Decodable {
    var response: TivanoResponse

    private enum CodingKeys: String, CodingKey {
        case id
        case result
        case error
    }

    private enum AssociatedKeys: String, CodingKey {
        case _0
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decodeIfPresent(UUID.self, forKey: .id)
        let error = try container.decodeIfPresent(TivanoFailure.self, forKey: .error)

        let result: TivanoResult?
        if container.contains(.result) {
            let resultContainer = try container.nestedContainer(
                keyedBy: DynamicCodingKey.self,
                forKey: .result
            )
            guard resultContainer.allKeys.count == 1, let key = resultContainer.allKeys.first else {
                throw TivanoWireError.malformed("Expected single key in result object")
            }
            switch key.stringValue {
            case "welcome":
                let nested = try resultContainer.nestedContainer(
                    keyedBy: AssociatedKeys.self,
                    forKey: key
                )
                let welcome = try nested.decode(TivanoWelcome.self, forKey: ._0)
                result = .welcome(welcome)
            case "info":
                let nested = try resultContainer.nestedContainer(
                    keyedBy: AssociatedKeys.self,
                    forKey: key
                )
                let info = try nested.decode(TivanoWelcome.self, forKey: ._0)
                result = .info(info)
            case "operation":
                let nested = try resultContainer.nestedContainer(
                    keyedBy: AssociatedKeys.self,
                    forKey: key
                )
                let outcome = try nested.decode(TivanoOutcome.self, forKey: ._0)
                result = .operation(outcome)
            default:
                result = .other(key.stringValue)
            }
        } else {
            result = nil
        }

        guard result != nil || error != nil else {
            throw TivanoWireError.malformed("Response object has neither result nor error")
        }

        self.response = TivanoResponse(id: id, result: result, error: error)
    }
}

public enum TivanoWire {
    public static let protocolVersion: Int = 1
    public static let draftAppendMethod: String = "draftAppend"
    public static let maxFrame: Int = 1_048_576

    /// 4-byte big-endian length + payload. Throws .emptyFrame / .frameTooLarge.
    public static func frame(_ payload: Data) throws -> Data {
        if payload.isEmpty {
            throw TivanoWireError.emptyFrame
        }
        if payload.count > maxFrame {
            throw TivanoWireError.frameTooLarge(payload.count)
        }
        var lengthBE = UInt32(payload.count).bigEndian
        var framed = Data(capacity: 4 + payload.count)
        withUnsafeBytes(of: &lengthBE) { framed.append(contentsOf: $0) }
        framed.append(payload)
        return framed
    }

    /// Removes and returns the first complete payload of `buffer`, or nil while incomplete.
    /// Throws .emptyFrame for a declared length of 0 and .frameTooLarge above `limit`.
    public static func takeFrame(_ buffer: inout Data, limit: Int = maxFrame) throws -> Data? {
        guard buffer.count >= 4 else {
            return nil
        }
        let s = buffer.startIndex
        let b0 = UInt32(buffer[s])
        let b1 = UInt32(buffer[buffer.index(s, offsetBy: 1)])
        let b2 = UInt32(buffer[buffer.index(s, offsetBy: 2)])
        let b3 = UInt32(buffer[buffer.index(s, offsetBy: 3)])
        let declared = Int((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)

        if declared == 0 {
            throw TivanoWireError.emptyFrame
        }
        if declared > limit {
            throw TivanoWireError.frameTooLarge(declared)
        }
        guard buffer.count >= 4 + declared else {
            return nil
        }

        let payloadStart = buffer.index(s, offsetBy: 4)
        let payloadEnd = buffer.index(payloadStart, offsetBy: declared)
        let payload = Data(buffer[payloadStart..<payloadEnd])
        buffer.removeFirst(4 + declared)
        return payload
    }

    public static func encodeHello(edition: TivanoEdition) throws -> Data {
        try makeEncoder().encode(WireHello(edition: edition, version: protocolVersion))
    }

    public static func encodeInfoRequest(id: UUID, instance: UUID) throws -> Data {
        let request = WireRequest(command: .info, id: id, instance: instance)
        return try makeEncoder().encode(request)
    }

    public static func encodeDraftAppendRequest(
        id: UUID,
        instance: UUID,
        draft: TivanoDraft,
        ticketID: UUID,
        issuedAt: Date
    ) throws -> Data {
        let ms = Int64((issuedAt.timeIntervalSince1970 * 1000).rounded(.down))
        let ticket = WireTicket(
            id: ticketID,
            instance: instance,
            issuedAtMilliseconds: ms
        )
        let payload = WireDraftAppendPayload(
            activate: draft.activate,
            attachments: draft.attachmentPaths,
            source: draft.source,
            text: draft.text,
            threadID: draft.threadID,
            ticket: ticket
        )
        let request = WireRequest(
            command: .draftAppend(payload),
            id: id,
            instance: instance
        )
        return try makeEncoder().encode(request)
    }

    /// Throws .malformed for anything that is not a response object.
    public static func decodeResponse(_ payload: Data) throws -> TivanoResponse {
        do {
            let envelope = try JSONDecoder().decode(DecodedResponseEnvelope.self, from: payload)
            return envelope.response
        } catch let wireError as TivanoWireError {
            throw wireError
        } catch {
            throw TivanoWireError.malformed(String(describing: error))
        }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
