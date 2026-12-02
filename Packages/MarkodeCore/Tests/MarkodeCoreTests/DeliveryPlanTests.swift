import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct DeliveryPlanTests {
    private let s1 = CaptureSession(
        createdAt: Date(timeIntervalSince1970: 1_700_000_000),
        frontmostApp: AppContext(name: "App1", bundleID: nil),
        frameSize: PixelSize(width: 1000, height: 800),
        scale: 2.0,
        windows: []
    )

    private let s2 = CaptureSession(
        createdAt: Date(timeIntervalSince1970: 1_700_000_100),
        frontmostApp: AppContext(name: "App2", bundleID: nil),
        frameSize: PixelSize(width: 1000, height: 800),
        scale: 2.0,
        windows: []
    )

    @Test
    func orderingRenumberingAndBudgetPriority() {
        let f1a = Fragment(
            sessionID: s1.id,
            number: 7,
            createdAt: Date(timeIntervalSince1970: 1_700_000_010),
            rect: PixelRect(x: 10, y: 10, width: 20, height: 20),
            note: "s1 first",
            window: nil,
            region: nil,
            nearbyText: []
        )
        let f1b = Fragment(
            sessionID: s1.id,
            number: 9,
            createdAt: Date(timeIntervalSince1970: 1_700_000_020),
            rect: PixelRect(x: 40, y: 40, width: 20, height: 20),
            note: "s1 second",
            window: nil,
            region: nil,
            nearbyText: []
        )
        let f2a = Fragment(
            sessionID: s2.id,
            number: 3,
            createdAt: Date(timeIntervalSince1970: 1_700_000_110),
            rect: PixelRect(x: 80, y: 80, width: 20, height: 20),
            note: "s2 first",
            window: nil,
            region: nil,
            nearbyText: []
        )
        let orphan = Fragment(
            sessionID: UUID(),
            number: 99,
            createdAt: Date(timeIntervalSince1970: 1_700_000_005),
            rect: PixelRect(x: 0, y: 0, width: 10, height: 10),
            note: "missing session",
            window: nil,
            region: nil,
            nearbyText: []
        )

        // Pass fragments out of order; missing-session fragment must be skipped
        let plan = DeliveryPlan.make(
            fragments: [f2a, orphan, f1b, f1a],
            sessions: [s2, s1],
            attachmentBudget: 3
        )

        #expect(plan.items.map(\.number) == [1, 2, 3])
        #expect(plan.items.map { $0.fragment.id } == [f1a.id, f1b.id, f2a.id])
        #expect(plan.sessions.map(\.id) == [s1.id, s2.id])

        // Budget 3 with 2 sessions and 3 fragments: the overviews take two slots and the last
        // slot carries all three close-ups on one contact sheet; full-size crops stay path-only.
        #expect(plan.images.map(\.fileName) == [
            "overview-1.png",
            "overview-2.png",
            "sheet-1.png",
            "crop-1.png",
            "crop-2.png",
            "crop-3.png",
        ])
        #expect(plan.attachedImages.map(\.fileName) == [
            "overview-1.png",
            "overview-2.png",
            "sheet-1.png",
        ])
        #expect(plan.images[0].numbers == [1, 2])
        #expect(plan.images[1].numbers == [3])
        #expect(plan.images[2].kind == .sheet)
        #expect(plan.images[2].numbers == [1, 2, 3])
        #expect(plan.images[2].sessionID == s1.id)
        #expect(plan.images[3...].allSatisfy { !$0.attached })
    }

    @Test
    func zeroBudgetAttachesNothing() {
        let f1 = Fragment(
            sessionID: s1.id,
            number: 1,
            createdAt: Date(timeIntervalSince1970: 1_700_000_010),
            rect: PixelRect(x: 10, y: 10, width: 20, height: 20),
            note: "one",
            window: nil,
            region: nil,
            nearbyText: []
        )
        let plan = DeliveryPlan.make(fragments: [f1], sessions: [s1], attachmentBudget: 0)
        #expect(plan.attachedImages.isEmpty)
        #expect(plan.images.count == 2)
        #expect(plan.images.allSatisfy { !$0.attached })
    }

    private struct ExpectedImage: Equatable {
        var fileName: String
        var kind: DeliveryImageKind
        var numbers: [Int]
        var attached: Bool

        init(
            _ fileName: String,
            _ kind: DeliveryImageKind,
            _ numbers: [Int],
            attached: Bool
        ) {
            self.fileName = fileName
            self.kind = kind
            self.numbers = numbers
            self.attached = attached
        }

        init(_ image: DeliveryImage) {
            self.fileName = image.fileName
            self.kind = image.kind
            self.numbers = image.numbers
            self.attached = image.attached
        }
    }

    private func makeFragments(
        sessionID: UUID,
        count: Int,
        startNumber: Int = 1,
        startTime: TimeInterval = 1_700_000_010
    ) -> [Fragment] {
        (0..<count).map { offset in
            Fragment(
                sessionID: sessionID,
                number: startNumber + offset,
                createdAt: Date(timeIntervalSince1970: startTime + Double(offset)),
                rect: PixelRect(x: 10, y: 10, width: 20, height: 20),
                note: "item \(startNumber + offset)",
                window: nil,
                region: nil,
                nearbyText: []
            )
        }
    }

    @Test
    func budget8OneSession10Items() {
        let fragments = makeFragments(sessionID: s1.id, count: 10)
        let plan = DeliveryPlan.make(fragments: fragments, sessions: [s1], attachmentBudget: 8)

        let expected: [ExpectedImage] =
            [ExpectedImage("overview-1.png", .overview, Array(1...10), attached: true)]
            + (1...6).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: true) }
            + [ExpectedImage("sheet-1.png", .sheet, [7, 8, 9, 10], attached: true)]
            + (7...10).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: false) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
    }

    @Test
    func budget8TwoSessions20Items() {
        let f1 = makeFragments(sessionID: s1.id, count: 10, startNumber: 1, startTime: 1_700_000_010)
        let f2 = makeFragments(sessionID: s2.id, count: 10, startNumber: 11, startTime: 1_700_000_110)
        let plan = DeliveryPlan.make(fragments: f1 + f2, sessions: [s1, s2], attachmentBudget: 8)

        let expected: [ExpectedImage] =
            [
                ExpectedImage("overview-1.png", .overview, Array(1...10), attached: true),
                ExpectedImage("overview-2.png", .overview, Array(11...20), attached: true),
            ]
            + (1...3).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: true) }
            + [
                ExpectedImage("sheet-1.png", .sheet, Array(4...9), attached: true),
                ExpectedImage("sheet-2.png", .sheet, Array(10...15), attached: true),
                ExpectedImage("sheet-3.png", .sheet, Array(16...20), attached: true),
            ]
            + (4...20).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: false) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
        let sheets = plan.images.filter { $0.kind == .sheet }
        #expect(sheets.map(\.sessionID) == [s1.id, s1.id, s2.id])
    }

    @Test
    func budget2OneSession10Items() {
        let fragments = makeFragments(sessionID: s1.id, count: 10)
        let plan = DeliveryPlan.make(fragments: fragments, sessions: [s1], attachmentBudget: 2)

        let expected: [ExpectedImage] =
            [
                ExpectedImage("overview-1.png", .overview, Array(1...10), attached: true),
                ExpectedImage("sheet-1.png", .sheet, Array(1...6), attached: true),
            ]
            + (1...10).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: false) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
    }

    @Test
    func budget8OneSession8Items() {
        let fragments = makeFragments(sessionID: s1.id, count: 8)
        let plan = DeliveryPlan.make(fragments: fragments, sessions: [s1], attachmentBudget: 8)

        let expected: [ExpectedImage] =
            [ExpectedImage("overview-1.png", .overview, Array(1...8), attached: true)]
            + (1...6).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: true) }
            + [ExpectedImage("sheet-1.png", .sheet, [7, 8], attached: true)]
            + (7...8).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: false) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
    }

    @Test
    func budget8OneSession7ItemsNoSheet() {
        let fragments = makeFragments(sessionID: s1.id, count: 7)
        let plan = DeliveryPlan.make(fragments: fragments, sessions: [s1], attachmentBudget: 8)

        let expected: [ExpectedImage] =
            [ExpectedImage("overview-1.png", .overview, Array(1...7), attached: true)]
            + (1...7).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: true) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
    }

    @Test
    func budget1OneSession5ItemsNoSheet() {
        let fragments = makeFragments(sessionID: s1.id, count: 5)
        let plan = DeliveryPlan.make(fragments: fragments, sessions: [s1], attachmentBudget: 1)

        let expected: [ExpectedImage] =
            [ExpectedImage("overview-1.png", .overview, Array(1...5), attached: true)]
            + (1...5).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: false) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
    }

    @Test
    func budget0OneSession5ItemsNoSheet() {
        let fragments = makeFragments(sessionID: s1.id, count: 5)
        let plan = DeliveryPlan.make(fragments: fragments, sessions: [s1], attachmentBudget: 0)

        let expected: [ExpectedImage] =
            [ExpectedImage("overview-1.png", .overview, Array(1...5), attached: false)]
            + (1...5).map { ExpectedImage("crop-\($0).png", .crop, [$0], attached: false) }

        #expect(plan.images.map(ExpectedImage.init) == expected)
    }
}
