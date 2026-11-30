import Foundation
import Testing
@testable import MarkodeCore

@Suite
struct PromptComposerTests {
    @Test
    func zhAndEnThreeItemOutputs() {
        let session = CaptureSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frontmostApp: AppContext(name: "Finder", bundleID: "com.apple.finder"),
            frameSize: PixelSize(width: 1440, height: 900),
            scale: 2.0,
            windows: []
        )
        let win = WindowContext(
            windowID: 10,
            appName: "Safari",
            bundleID: "com.apple.Safari",
            title: "Pricing",
            frame: PixelRect(x: 0, y: 0, width: 1200, height: 800)
        )

        let f1 = Fragment(
            sessionID: session.id,
            number: 1,
            createdAt: Date(timeIntervalSince1970: 1_700_000_001),
            rect: PixelRect(x: 900, y: 50, width: 100, height: 40),
            note: "  按钮文字太小  ",
            window: win,
            region: .topRight,
            nearbyText: ["Pro", "$29/mo", "Start", "Cancel", "Ignored5th"]
        )
        let f2 = Fragment(
            sessionID: session.id,
            number: 2,
            createdAt: Date(timeIntervalSince1970: 1_700_000_002),
            rect: PixelRect(x: 100, y: 400, width: 80, height: 40),
            note: "   ",
            window: nil,
            region: .left,
            nearbyText: []
        )
        let f3 = Fragment(
            sessionID: session.id,
            number: 3,
            createdAt: Date(timeIntervalSince1970: 1_700_000_003),
            rect: PixelRect(x: 500, y: 500, width: 80, height: 40),
            note: "Align baseline",
            window: nil,
            region: nil,
            nearbyText: ["Footer"]
        )

        // Construct a 3-item plan with 2 attached images (overview-1 for #1–#3, crop-1) and 1 path-only (crop-3)
        let items = [
            DeliveryItem(number: 1, fragment: f1),
            DeliveryItem(number: 2, fragment: f2),
            DeliveryItem(number: 3, fragment: f3),
        ]
        let images = [
            DeliveryImage(
                kind: .overview,
                fileName: "overview-1.png",
                sessionID: session.id,
                numbers: [1, 2, 3],
                attached: true
            ),
            DeliveryImage(
                kind: .crop,
                fileName: "crop-1.png",
                sessionID: session.id,
                numbers: [1],
                attached: true
            ),
            DeliveryImage(
                kind: .crop,
                fileName: "crop-3.png",
                sessionID: session.id,
                numbers: [3],
                attached: false
            ),
        ]
        let plan = DeliveryPlan(items: items, sessions: [session], images: images)
        let bundleDir = URL(fileURLWithPath: "/tmp/markode-bundle-test", isDirectory: true)

        let zh = PromptComposer.compose(plan: plan, bundleDirectory: bundleDir, language: .zhHans)
        #expect(zh.contains("请按下面 3 处界面标注修改。编号对应截图里的红框编号。"))
        #expect(zh.contains("#1 Safari「Pricing」 · 窗口右上"))
        #expect(zh.contains("附近文字：Pro｜$29/mo｜Start｜Cancel"))
        #expect(!zh.contains("Ignored5th"))
        #expect(zh.contains("修改：按钮文字太小"))
        #expect(zh.contains("#2 Finder · 屏幕左侧"))
        #expect(zh.contains("修改：（未填写备注）"))
        #expect(zh.contains("#3 Finder\n附近文字：Footer\n修改：Align baseline"))
        #expect(zh.contains("附图（按顺序）：\n1. 定位图：#1–#3 在屏幕上的位置\n2. #1 局部原图"))
        #expect(zh.contains("未附上的图片（需要时直接读取）：\n- #3 局部原图：`/tmp/markode-bundle-test/crop-3.png`"))
        #expect(zh.hasSuffix("完整标注包：`/tmp/markode-bundle-test/manifest.json`"))

        let en = PromptComposer.compose(plan: plan, bundleDirectory: bundleDir, language: .en)
        #expect(en.contains("Please make these 3 UI changes. Numbers match the numbered red boxes in the screenshots."))
        #expect(en.contains("#1 Safari — “Pricing” · top-right of the window"))
        #expect(en.contains("Nearby text: Pro | $29/mo | Start | Cancel"))
        #expect(en.contains("Change: 按钮文字太小"))
        #expect(en.contains("#2 Finder · left side of the screen"))
        #expect(en.contains("Change: (no note)"))
        #expect(en.contains("Attached images, in order:\n1. Overview: where #1–#3 are on screen\n2. Close-up of #1"))
        #expect(en.contains("Images not attached (read them directly if needed):\n- Close-up of #3: `/tmp/markode-bundle-test/crop-3.png`"))
        #expect(en.hasSuffix("Full bundle: `/tmp/markode-bundle-test/manifest.json`"))
    }

    @Test
    func nonContiguousNumbersSingleEnglishHeaderAndBudgetZero() {
        let session = CaptureSession(
            frontmostApp: nil,
            frameSize: PixelSize(width: 800, height: 600),
            scale: 2.0,
            windows: []
        )
        let f1 = Fragment(
            sessionID: session.id,
            number: 1,
            rect: PixelRect(x: 10, y: 10, width: 20, height: 20),
            note: "Fix padding",
            window: nil,
            region: nil,
            nearbyText: []
        )

        // Single item English header + budget 0
        let singlePlan = DeliveryPlan.make(fragments: [f1], sessions: [session], attachmentBudget: 0)
        let bundleDir = URL(fileURLWithPath: "/tmp/bundle-0", isDirectory: true)

        let enSingle = PromptComposer.compose(plan: singlePlan, bundleDirectory: bundleDir, language: .en)
        #expect(enSingle.hasPrefix("Please make this UI change. The number matches the numbered red box in the screenshots."))
        #expect(enSingle.contains("#1 Unknown app"))
        #expect(enSingle.contains("Screenshots (read them directly):"))

        let zhZero = PromptComposer.compose(plan: singlePlan, bundleDirectory: bundleDir, language: .zhHans)
        #expect(zhZero.contains("#1 未知应用"))
        #expect(zhZero.contains("截图（请直接读取）："))

        // Non-contiguous numbers "#1、#3" and "#1, #3"
        let nonContiguousPlan = DeliveryPlan(
            items: [DeliveryItem(number: 1, fragment: f1)],
            sessions: [session],
            images: [
                DeliveryImage(
                    kind: .overview,
                    fileName: "overview-1.png",
                    sessionID: session.id,
                    numbers: [1, 3],
                    attached: true
                ),
            ]
        )
        let zhNC = PromptComposer.compose(plan: nonContiguousPlan, bundleDirectory: bundleDir, language: .zhHans)
        #expect(zhNC.contains("1. 定位图：#1、#3 在屏幕上的位置"))

        let enNC = PromptComposer.compose(plan: nonContiguousPlan, bundleDirectory: bundleDir, language: .en)
        #expect(enNC.contains("1. Overview: where #1, #3 are on screen"))

        #expect(PromptLanguage.preferred(from: ["zh-Hans-CN", "en-US"]) == .zhHans)
        #expect(PromptLanguage.preferred(from: ["en-US", "zh-Hans"]) == .en)
        #expect(PromptLanguage.preferred(from: []) == .en)
    }
}
