import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct TivanoWireTests {
    @Test
    func framingRoundTripIncompleteMultipleAndErrors() throws {
        let p1 = Data("first-payload".utf8)
        let p2 = Data("second-payload".utf8)
        let f1 = try TivanoWire.frame(p1)
        let f2 = try TivanoWire.frame(p2)

        // Incomplete header and incomplete payload return nil without mutating buffer
        var shortHeader = Data([0x00, 0x00])
        #expect(try TivanoWire.takeFrame(&shortHeader) == nil)
        #expect(shortHeader.count == 2)

        var partialFrame = Data(f1.prefix(6))
        #expect(try TivanoWire.takeFrame(&partialFrame) == nil)
        #expect(partialFrame.count == 6)

        // Two frames in one buffer (also exercising non-zero startIndex slice after first removal)
        var combined = Data([0xFF]) // prefix byte so dropFirst creates a slice
        combined.append(f1)
        combined.append(f2)
        var slice = combined.dropFirst()

        let out1 = try TivanoWire.takeFrame(&slice)
        #expect(out1 == p1)
        let out2 = try TivanoWire.takeFrame(&slice)
        #expect(out2 == p2)
        #expect(slice.isEmpty)

        // Empty frame errors
        #expect(throws: TivanoWireError.emptyFrame) {
            _ = try TivanoWire.frame(Data())
        }
        var zeroHeader = Data([0, 0, 0, 0])
        #expect(throws: TivanoWireError.emptyFrame) {
            _ = try TivanoWire.takeFrame(&zeroHeader)
        }

        // Too-large frame errors
        let oversized = Data(repeating: 0x41, count: TivanoWire.maxFrame + 1)
        #expect(throws: TivanoWireError.frameTooLarge(TivanoWire.maxFrame + 1)) {
            _ = try TivanoWire.frame(oversized)
        }
        var hugeHeader = Data([0x00, 0x20, 0x00, 0x00]) // 2 MiB
        #expect(throws: TivanoWireError.frameTooLarge(2_097_152)) {
            _ = try TivanoWire.takeFrame(&hugeHeader)
        }
    }

    @Test
    func exactHelloInfoAndDraftAppendEncoding() throws {
        let helloData = try TivanoWire.encodeHello(edition: .release)
        #expect(String(decoding: helloData, as: UTF8.self) == #"{"edition":"release","version":1}"#)

        let reqID = try #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        let instanceID = try #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222"))
        let infoData = try TivanoWire.encodeInfoRequest(id: reqID, instance: instanceID)
        #expect(
            String(decoding: infoData, as: UTF8.self)
                == #"{"command":{"info":{}},"id":"11111111-1111-1111-1111-111111111111","instance":"22222222-2222-2222-2222-222222222222"}"#
        )

        let ticketID = try #require(UUID(uuidString: "33333333-3333-3333-3333-333333333333"))
        let issuedAt = Date(timeIntervalSince1970: 1_700_000_000.456)

        // Without threadID
        let draftNilThread = TivanoDraft(
            text: "Hello Tivano",
            attachmentPaths: ["/tmp/a.png", "/tmp/b.png"],
            threadID: nil,
            activate: true,
            source: "Markode"
        )
        let dataNil = try TivanoWire.encodeDraftAppendRequest(
            id: reqID,
            instance: instanceID,
            draft: draftNilThread,
            ticketID: ticketID,
            issuedAt: issuedAt
        )
        let rootNil = try #require(
            try JSONSerialization.jsonObject(with: dataNil) as? [String: Any]
        )
        #expect(rootNil["id"] as? String == reqID.uuidString)
        #expect(rootNil["instance"] as? String == instanceID.uuidString)
        let cmdNil = try #require(rootNil["command"] as? [String: Any])
        let daNil = try #require(cmdNil["draftAppend"] as? [String: Any])
        let innerNil = try #require(daNil["_0"] as? [String: Any])
        #expect(innerNil["text"] as? String == "Hello Tivano")
        #expect(innerNil["attachments"] as? [String] == ["/tmp/a.png", "/tmp/b.png"])
        #expect(innerNil["activate"] as? Bool == true)
        #expect(innerNil["source"] as? String == "Markode")
        #expect(innerNil["threadID"] == nil)

        let ticketDict = try #require(innerNil["ticket"] as? [String: Any])
        #expect(ticketDict["id"] as? String == ticketID.uuidString)
        #expect(ticketDict["instance"] as? String == instanceID.uuidString)
        #expect((ticketDict["issuedAtMilliseconds"] as? NSNumber)?.int64Value == 1_700_000_000_456)

        // With threadID set
        let threadID = try #require(UUID(uuidString: "44444444-4444-4444-4444-444444444444"))
        let draftWithThread = TivanoDraft(
            text: "Targeted",
            attachmentPaths: [],
            threadID: threadID,
            activate: false
        )
        let dataThread = try TivanoWire.encodeDraftAppendRequest(
            id: reqID,
            instance: instanceID,
            draft: draftWithThread,
            ticketID: ticketID,
            issuedAt: issuedAt
        )
        let rootThread = try #require(
            try JSONSerialization.jsonObject(with: dataThread) as? [String: Any]
        )
        let innerThread = try #require(
            ((rootThread["command"] as? [String: Any])?["draftAppend"] as? [String: Any])?["_0"]
                as? [String: Any]
        )
        #expect(innerThread["threadID"] as? String == threadID.uuidString)
    }

    @Test
    func decodeResponseVariantsAndMalformed() throws {
        let instanceUUID = try #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let welcomeJSON = """
        {"result":{"welcome":{"_0":{"edition":"release","extraUnknown":42,"instance":"\(instanceUUID.uuidString)","maxFrame":1048576,"maxText":65536,"methods":["info","draftAppend"],"version":1}}}}
        """
        let welcomeResp = try TivanoWire.decodeResponse(Data(welcomeJSON.utf8))
        #expect(welcomeResp.id == nil)
        #expect(welcomeResp.error == nil)
        guard case .welcome(let welcome) = welcomeResp.result else {
            Issue.record("Expected .welcome result")
            return
        }
        #expect(welcome.edition == .release)
        #expect(welcome.instance == instanceUUID)
        #expect(welcome.supportsDraftAppend)
        #expect(welcome.maxText == 65_536)

        let reqUUID = try #require(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))
        let threadUUID = try #require(UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC"))
        let opJSON = """
        {"id":"\(reqUUID.uuidString)","result":{"operation":{"_0":{"state":"ended","threadID":"\(threadUUID.uuidString)","updatedAt":"2026-11-30T00:00:00Z"}}}}
        """
        let opResp = try TivanoWire.decodeResponse(Data(opJSON.utf8))
        #expect(opResp.id == reqUUID)
        #expect(opResp.result == .operation(TivanoOutcome(state: "ended", threadID: threadUUID, error: nil)))

        let errJSON = #"{"error":{"code":"notFound"},"id":"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"}"#
        let errResp = try TivanoWire.decodeResponse(Data(errJSON.utf8))
        #expect(errResp.id == reqUUID)
        #expect(errResp.error == TivanoFailure(code: "notFound", detail: nil))
        #expect(errResp.result == nil)

        let otherJSON = #"{"id":"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB","result":{"providers":{"_0":[]}}}"#
        let otherResp = try TivanoWire.decodeResponse(Data(otherJSON.utf8))
        #expect(otherResp.result == .other("providers"))

        #expect(throws: TivanoWireError.self) {
            _ = try TivanoWire.decodeResponse(Data("not json at all".utf8))
        }
        #expect(throws: TivanoWireError.self) {
            _ = try TivanoWire.decodeResponse(Data("{}".utf8))
        }
    }

    @Test
    func attachmentRoomParsesOnlyBoundsDetail() {
        #expect(TivanoFailure(code: "bounds", detail: "attachment_room=3").attachmentRoom == 3)
        #expect(TivanoFailure(code: "bounds", detail: "attachment_room=0").attachmentRoom == 0)
        #expect(TivanoFailure(code: "bounds", detail: "client_text_limit").attachmentRoom == nil)
        #expect(TivanoFailure(code: "bounds", detail: "attachment_room=-1").attachmentRoom == nil)
        #expect(TivanoFailure(code: "bounds").attachmentRoom == nil)
        #expect(TivanoFailure(code: "notFound", detail: "attachment_room=3").attachmentRoom == nil)
    }
}
