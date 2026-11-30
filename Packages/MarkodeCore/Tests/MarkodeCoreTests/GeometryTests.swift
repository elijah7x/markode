import CoreGraphics
import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct GeometryTests {
    @Test
    func outwardRoundingFromCGRect() {
        let positive = PixelRect(CGRect(x: 10.2, y: 20.8, width: 30.1, height: 40.3))
        #expect(positive == PixelRect(x: 10, y: 20, width: 31, height: 42))

        let negative = PixelRect(CGRect(x: -1.2, y: -0.5, width: 2.4, height: 1.5))
        #expect(negative == PixelRect(x: -2, y: -1, width: 4, height: 2))

        let exact = PixelRect(CGRect(x: 5, y: 6, width: 10, height: 20))
        #expect(exact == PixelRect(x: 5, y: 6, width: 10, height: 20))

        #expect(PixelRect(CGRect.null) == PixelRect(x: 0, y: 0, width: 0, height: 0))
        #expect(PixelRect(CGRect.infinite) == PixelRect(x: 0, y: 0, width: 0, height: 0))
        #expect(PixelRect(CGRect.null).isEmpty)
        #expect(PixelRect(CGRect.null).area == 0)
    }

    @Test
    func containsEdgesExpandedIntersectionAndClamped() {
        let rect = PixelRect(x: 10, y: 20, width: 30, height: 40)
        #expect(rect.area == 1200)
        #expect(rect.midX == 25)
        #expect(rect.midY == 40)
        #expect(!rect.isEmpty)

        // Half-open edges: [10, 40) x [20, 60)
        #expect(rect.contains(x: 10, y: 20))
        #expect(rect.contains(x: 39, y: 59))
        #expect(!rect.contains(x: 40, y: 20))
        #expect(!rect.contains(x: 10, y: 60))
        #expect(!rect.contains(x: 9, y: 20))
        #expect(!rect.contains(x: 10, y: 19))

        let grown = rect.expanded(by: 5)
        #expect(grown == PixelRect(x: 5, y: 15, width: 40, height: 50))
        let shrunk = rect.expanded(by: -5)
        #expect(shrunk == PixelRect(x: 15, y: 25, width: 20, height: 30))

        let other = PixelRect(x: 25, y: 50, width: 40, height: 30)
        #expect(rect.intersection(other) == PixelRect(x: 25, y: 50, width: 15, height: 10))

        // Touching edge and disjoint yield nil
        let touching = PixelRect(x: 40, y: 20, width: 10, height: 10)
        #expect(rect.intersection(touching) == nil)
        let disjoint = PixelRect(x: 100, y: 100, width: 10, height: 10)
        #expect(rect.intersection(disjoint) == nil)

        // Clamping
        let overflowing = PixelRect(x: -10, y: 15, width: 25, height: 100)
        let clamped = overflowing.clamped(to: PixelSize(width: 100, height: 80))
        #expect(clamped == PixelRect(x: 0, y: 15, width: 15, height: 65))
        #expect(PixelRect(x: 200, y: 200, width: 10, height: 10).clamped(to: PixelSize(width: 100, height: 80)) == nil)
    }

    @Test
    func regionHintAllCellsOutsideAndEmpty() {
        let container = PixelRect(x: 100, y: 200, width: 300, height: 300)

        let cases: [(Int, Int, RegionHint)] = [
            (120, 220, .topLeft),
            (250, 220, .top),
            (380, 220, .topRight),
            (120, 350, .left),
            (250, 350, .center),
            (380, 350, .right),
            (120, 480, .bottomLeft),
            (250, 480, .bottom),
            (380, 480, .bottomRight),
        ]

        for (cx, cy, expected) in cases {
            let box = PixelRect(x: cx - 5, y: cy - 5, width: 10, height: 10)
            #expect(RegionHint.locate(box, in: container) == expected)
        }

        // Centers outside container clamp into it first
        let farTopLeft = PixelRect(x: -500, y: -500, width: 10, height: 10)
        #expect(RegionHint.locate(farTopLeft, in: container) == .topLeft)

        let farBottomRight = PixelRect(x: 5000, y: 5000, width: 10, height: 10)
        #expect(RegionHint.locate(farBottomRight, in: container) == .bottomRight)

        // Empty container returns .center
        let emptyContainer = PixelRect(x: 0, y: 0, width: 0, height: 0)
        #expect(RegionHint.locate(farTopLeft, in: emptyContainer) == .center)
    }

    @Test
    func captureSessionWindowLookupPrefersFrontmost() {
        let front = WindowContext(
            windowID: 1,
            appName: "FrontApp",
            bundleID: "com.example.front",
            title: "Main",
            frame: PixelRect(x: 100, y: 100, width: 400, height: 300)
        )
        let back = WindowContext(
            windowID: 2,
            appName: "BackApp",
            bundleID: "com.example.back",
            title: "Background",
            frame: PixelRect(x: 0, y: 0, width: 800, height: 600)
        )
        let session = CaptureSession(
            frontmostApp: AppContext(name: "FrontApp", bundleID: "com.example.front"),
            frameSize: PixelSize(width: 1000, height: 800),
            scale: 2.0,
            windows: [front, back]
        )

        let inBoth = PixelRect(x: 200, y: 200, width: 20, height: 20)
        #expect(session.window(containing: inBoth) == front)

        let inBackOnly = PixelRect(x: 20, y: 20, width: 20, height: 20)
        #expect(session.window(containing: inBackOnly) == back)

        let outsideAll = PixelRect(x: 900, y: 700, width: 20, height: 20)
        #expect(session.window(containing: outsideAll) == nil)
    }
}
