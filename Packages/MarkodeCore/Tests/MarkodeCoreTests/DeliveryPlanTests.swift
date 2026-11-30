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

        // Budget 3 with 2 sessions and 3 fragments -> overview-1, overview-2, crop-1 attached first
        #expect(plan.images.map(\.fileName) == [
            "overview-1.png",
            "overview-2.png",
            "crop-1.png",
            "crop-2.png",
            "crop-3.png",
        ])
        #expect(plan.attachedImages.map(\.fileName) == [
            "overview-1.png",
            "overview-2.png",
            "crop-1.png",
        ])
        #expect(plan.images[0].numbers == [1, 2])
        #expect(plan.images[1].numbers == [3])
        #expect(plan.images[2].numbers == [1])
        #expect(plan.images[3].attached == false)
        #expect(plan.images[4].attached == false)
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
}
