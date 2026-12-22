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
        #expect(zh.contains("请按下面 3 处界面标注修改。编号对应截图里的蓝框编号。"))
        #expect(zh.contains("#1 Safari「Pricing」 · 窗口右上"))
        #expect(zh.contains("框内文字：Pro｜$29/mo｜Start｜Cancel"))
        #expect(!zh.contains("Ignored5th"))
        #expect(zh.contains("修改：按钮文字太小"))
        #expect(zh.contains("#2 Finder · 屏幕左侧"))
        #expect(zh.contains("修改：（未填写备注）"))
        #expect(zh.contains("#3 Finder\n框内文字：Footer\n修改：Align baseline"))
        #expect(zh.contains("附图（按顺序）：\n1. 定位图：#1–#3 在屏幕上的位置\n2. #1 局部原图"))
        #expect(zh.contains("未附上的图片（需要时直接读取）：\n- #3 局部原图：`/tmp/markode-bundle-test/crop-3.png`"))
        #expect(zh.hasSuffix("完整标注包：`/tmp/markode-bundle-test/manifest.json`"))

        let en = PromptComposer.compose(plan: plan, bundleDirectory: bundleDir, language: .en)
        #expect(en.contains("Please make these 3 UI changes. Numbers match the numbered blue boxes in the screenshots."))
        #expect(en.contains("#1 Safari — “Pricing” · top-right of the window"))
        #expect(en.contains("Text in the marked area: Pro | $29/mo | Start | Cancel"))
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
        #expect(enSingle.hasPrefix("Please make this UI change. The number matches the numbered blue box in the screenshots."))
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

    @Test
    func sheetImageLinesInZhAndEn() {
        let session = CaptureSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frontmostApp: AppContext(name: "Safari", bundleID: "com.apple.Safari"),
            frameSize: PixelSize(width: 1200, height: 800),
            scale: 2.0,
            windows: []
        )
        let f1 = Fragment(
            sessionID: session.id,
            number: 1,
            rect: PixelRect(x: 10, y: 10, width: 20, height: 20),
            note: "First",
            window: nil,
            region: nil,
            nearbyText: []
        )
        let f2 = Fragment(
            sessionID: session.id,
            number: 2,
            rect: PixelRect(x: 40, y: 40, width: 20, height: 20),
            note: "Second",
            window: nil,
            region: nil,
            nearbyText: []
        )

        let plan = DeliveryPlan(
            items: [
                DeliveryItem(number: 1, fragment: f1),
                DeliveryItem(number: 2, fragment: f2),
            ],
            sessions: [session],
            images: [
                DeliveryImage(
                    kind: .overview,
                    fileName: "overview-1.png",
                    sessionID: session.id,
                    numbers: [1, 2],
                    attached: true
                ),
                DeliveryImage(
                    kind: .sheet,
                    fileName: "sheet-1.png",
                    sessionID: session.id,
                    numbers: [1, 2],
                    attached: true
                ),
                DeliveryImage(
                    kind: .crop,
                    fileName: "crop-1.png",
                    sessionID: session.id,
                    numbers: [1],
                    attached: false
                ),
                DeliveryImage(
                    kind: .crop,
                    fileName: "crop-2.png",
                    sessionID: session.id,
                    numbers: [2],
                    attached: false
                ),
                DeliveryImage(
                    kind: .sheet,
                    fileName: "sheet-2.png",
                    sessionID: session.id,
                    numbers: [1, 2],
                    attached: false
                ),
            ]
        )
        let bundleDir = URL(fileURLWithPath: "/tmp/markode-sheet-prompt", isDirectory: true)

        let zh = PromptComposer.compose(plan: plan, bundleDirectory: bundleDir, language: .zhHans)
        #expect(zh.contains("2. #1–#2 局部原图合集"))
        #expect(zh.contains("- #1–#2 局部原图合集：`/tmp/markode-sheet-prompt/sheet-2.png`"))

        let en = PromptComposer.compose(plan: plan, bundleDirectory: bundleDir, language: .en)
        #expect(en.contains("2. Close-ups of #1–#2 on one sheet"))
        #expect(en.contains("- Close-ups of #1–#2 on one sheet: `/tmp/markode-sheet-prompt/sheet-2.png`"))
    }

    @Test
    func composeDraftSingleAndThreeItemsInZhAndEn() {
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
            note: "  按钮文字\n  太小\t了  ",
            window: win,
            region: .topRight,
            nearbyText: ["Pro", "$29/mo", "Start"]
        )
        let f2 = Fragment(
            sessionID: session.id,
            number: 2,
            createdAt: Date(timeIntervalSince1970: 1_700_000_002),
            rect: PixelRect(x: 100, y: 400, width: 80, height: 40),
            note: "  \n\t ",
            window: nil,
            region: .left,
            nearbyText: ["SidebarOCR"]
        )
        let f3 = Fragment(
            sessionID: session.id,
            number: 3,
            createdAt: Date(timeIntervalSince1970: 1_700_000_003),
            rect: PixelRect(x: 500, y: 500, width: 80, height: 40),
            note: "Align\r\nbaseline",
            window: nil,
            region: nil,
            nearbyText: ["FooterOCR"]
        )

        let detailsURL = URL(
            fileURLWithPath: "/tmp/markode-bundle-test/annotations.md",
            isDirectory: false
        )

        // 1 item: k == 1 (1 attached image) and k == 0 (no attached images)
        let singleAttachedPlan = DeliveryPlan(
            items: [DeliveryItem(number: 1, fragment: f1)],
            sessions: [session],
            images: [
                DeliveryImage(
                    kind: .overview,
                    fileName: "overview-1.png",
                    sessionID: session.id,
                    numbers: [1],
                    attached: true
                ),
                DeliveryImage(
                    kind: .crop,
                    fileName: "crop-1.png",
                    sessionID: session.id,
                    numbers: [1],
                    attached: false
                ),
            ]
        )
        let singleUnattachedPlan = DeliveryPlan.make(
            fragments: [f1],
            sessions: [session],
            attachmentBudget: 0
        )

        let zhSingleAttached = PromptComposer.composeDraft(
            plan: singleAttachedPlan,
            detailsURL: detailsURL,
            language: .zhHans
        )
        #expect(
            zhSingleAttached == """
            请按下面 1 处界面标注修改，编号对应截图中的蓝框：
            #1 按钮文字
               太小 了
            附图 1 张；每张图的内容、窗口与位置、框内文字和全部图片路径见：`/tmp/markode-bundle-test/annotations.md`
            """
        )

        let enSingleAttached = PromptComposer.composeDraft(
            plan: singleAttachedPlan,
            detailsURL: detailsURL,
            language: .en
        )
        #expect(
            enSingleAttached == """
            Please make this UI change. The number matches the blue box in the screenshots:
            #1 按钮文字
               太小 了
            1 image attached. What it shows, windows, positions, text in the marked area and all image paths: `/tmp/markode-bundle-test/annotations.md`
            """
        )

        let zhSingleZero = PromptComposer.composeDraft(
            plan: singleUnattachedPlan,
            detailsURL: detailsURL,
            language: .zhHans
        )
        #expect(
            zhSingleZero == """
            请按下面 1 处界面标注修改，编号对应截图中的蓝框：
            #1 按钮文字
               太小 了
            截图未附上；窗口与位置、框内文字和全部图片路径见：`/tmp/markode-bundle-test/annotations.md`
            """
        )

        let enSingleZero = PromptComposer.composeDraft(
            plan: singleUnattachedPlan,
            detailsURL: detailsURL,
            language: .en
        )
        #expect(
            enSingleZero == """
            Please make this UI change. The number matches the blue box in the screenshots:
            #1 按钮文字
               太小 了
            Screenshots aren't attached. Windows, positions, text in the marked area and all image paths: `/tmp/markode-bundle-test/annotations.md`
            """
        )

        // 3 items: k == 2 (k > 1) and k == 0
        let threeAttachedPlan = DeliveryPlan(
            items: [
                DeliveryItem(number: 1, fragment: f1),
                DeliveryItem(number: 2, fragment: f2),
                DeliveryItem(number: 3, fragment: f3),
            ],
            sessions: [session],
            images: [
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
        )
        let threeUnattachedPlan = DeliveryPlan.make(
            fragments: [f1, f2, f3],
            sessions: [session],
            attachmentBudget: 0
        )

        let zhThreeAttached = PromptComposer.composeDraft(
            plan: threeAttachedPlan,
            detailsURL: detailsURL,
            language: .zhHans
        )
        #expect(
            zhThreeAttached == """
            请按下面 3 处界面标注修改，编号对应截图中的蓝框：
            #1 按钮文字
               太小 了
            #2 （未填写备注，见截图）
            #3 Align
               baseline
            附图 2 张；每张图的内容、窗口与位置、框内文字和全部图片路径见：`/tmp/markode-bundle-test/annotations.md`
            """
        )

        let enThreeAttached = PromptComposer.composeDraft(
            plan: threeAttachedPlan,
            detailsURL: detailsURL,
            language: .en
        )
        #expect(
            enThreeAttached == """
            Please make these 3 UI changes. Numbers match the blue boxes in the screenshots:
            #1 按钮文字
               太小 了
            #2 (no note; see the screenshot)
            #3 Align
               baseline
            2 images attached. What each shows, windows, positions, text in the marked area and all image paths: `/tmp/markode-bundle-test/annotations.md`
            """
        )

        let zhThreeZero = PromptComposer.composeDraft(
            plan: threeUnattachedPlan,
            detailsURL: detailsURL,
            language: .zhHans
        )
        #expect(
            zhThreeZero == """
            请按下面 3 处界面标注修改，编号对应截图中的蓝框：
            #1 按钮文字
               太小 了
            #2 （未填写备注，见截图）
            #3 Align
               baseline
            截图未附上；窗口与位置、框内文字和全部图片路径见：`/tmp/markode-bundle-test/annotations.md`
            """
        )

        let enThreeZero = PromptComposer.composeDraft(
            plan: threeUnattachedPlan,
            detailsURL: detailsURL,
            language: .en
        )
        #expect(
            enThreeZero == """
            Please make these 3 UI changes. Numbers match the blue boxes in the screenshots:
            #1 按钮文字
               太小 了
            #2 (no note; see the screenshot)
            #3 Align
               baseline
            Screenshots aren't attached. Windows, positions, text in the marked area and all image paths: `/tmp/markode-bundle-test/annotations.md`
            """
        )

        // Multi-line structured note (nested bullets, blank line, and indented code) preserves newlines & relative indentation.
        let structuredFragment = Fragment(
            sessionID: session.id,
            number: 1,
            rect: PixelRect(x: 10, y: 10, width: 100, height: 40),
            note: "修改点：\n- 间距 12pt\n  - 子项对齐\n\n示例代码：\n  if ok {\n    run()\n  }",
            window: nil,
            region: nil,
            nearbyText: []
        )
        let structuredPlan = DeliveryPlan(
            items: [DeliveryItem(number: 1, fragment: structuredFragment)],
            sessions: [session],
            images: []
        )
        let structuredDraft = PromptComposer.composeDraft(
            plan: structuredPlan,
            detailsURL: detailsURL,
            language: .zhHans
        )
        #expect(
            structuredDraft == """
            请按下面 1 处界面标注修改，编号对应截图中的蓝框：
            #1 修改点：
               - 间距 12pt
                 - 子项对齐

               示例代码：
                 if ok {
                   run()
                 }
            截图未附上；窗口与位置、框内文字和全部图片路径见：`/tmp/markode-bundle-test/annotations.md`
            """
        )

        let allDrafts = [
            zhSingleAttached,
            enSingleAttached,
            zhSingleZero,
            enSingleZero,
            zhThreeAttached,
            enThreeAttached,
            zhThreeZero,
            enThreeZero,
        ]
        for draft in allDrafts {
            for ocrToken in ["Pro", "$29/mo", "Start", "SidebarOCR", "FooterOCR"] {
                #expect(!draft.contains(ocrToken))
            }
        }
    }

    @Test
    func replacesControlsAndKeepsLineBreaks() {
        let rect = PixelRect(x: 0, y: 0, width: 20, height: 20)
        let fragment = Fragment(
            sessionID: UUID(), number: 1, createdAt: Date(), rect: rect,
            note: "one\u{1B}two\nthree",
            window: WindowContext(windowID: 1, appName: "App", bundleID: "app", title: "A\u{0}B", frame: rect),
            region: nil, nearbyText: ["left\u{7F}right"]
        )
        let text = PromptComposer.composeSingleItem(fragment: fragment, session: nil, language: .en)
        #expect(text.contains("A B"))
        #expect(text.contains("left right"))
        #expect(text.contains("one two\nthree"))
    }

    @Test
    func composeSingleItemRichFragmentInZhAndEn() {
        let session = CaptureSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frontmostApp: AppContext(name: "Finder", bundleID: "com.apple.finder"),
            frameSize: PixelSize(width: 1440, height: 900),
            scale: 2.0,
            windows: []
        )
        let window = WindowContext(
            windowID: 42,
            appName: "Safari",
            bundleID: "com.apple.Safari",
            title: "Pricing",
            frame: PixelRect(x: 0, y: 0, width: 1200, height: 800)
        )
        let fragment = Fragment(
            sessionID: session.id,
            number: 3,
            createdAt: Date(timeIntervalSince1970: 1_700_000_001),
            rect: PixelRect(x: 900, y: 50, width: 100, height: 40),
            note: "  按钮文字太小  ",
            window: window,
            region: .topRight,
            nearbyText: ["Pro", "$29/mo", "Start", "Cancel", "Ignored5th"]
        )

        let zh = PromptComposer.composeSingleItem(
            fragment: fragment,
            session: session,
            language: .zhHans
        )
        #expect(
            zh == """
            #3 Safari「Pricing」 · 窗口右上
            框内文字：Pro｜$29/mo｜Start｜Cancel
            修改：按钮文字太小
            """
        )

        let en = PromptComposer.composeSingleItem(
            fragment: fragment,
            session: session,
            language: .en
        )
        #expect(
            en == """
            #3 Safari — “Pricing” · top-right of the window
            Text in the marked area: Pro | $29/mo | Start | Cancel
            Change: 按钮文字太小
            """
        )
    }

    @Test
    func composeSingleItemEmptyNoteAndFallbacksInZhAndEn() {
        let sessionWithApp = CaptureSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frontmostApp: AppContext(name: "Finder", bundleID: "com.apple.finder"),
            frameSize: PixelSize(width: 1440, height: 900),
            scale: 2.0,
            windows: []
        )
        let sessionWithoutApp = CaptureSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frontmostApp: nil,
            frameSize: PixelSize(width: 1440, height: 900),
            scale: 2.0,
            windows: []
        )

        let screenRegionFragment = Fragment(
            sessionID: sessionWithApp.id,
            number: 2,
            createdAt: Date(timeIntervalSince1970: 1_700_000_002),
            rect: PixelRect(x: 100, y: 400, width: 80, height: 40),
            note: "   \n ",
            window: nil,
            region: .left,
            nearbyText: []
        )

        let zhFrontmost = PromptComposer.composeSingleItem(
            fragment: screenRegionFragment,
            session: sessionWithApp,
            language: .zhHans
        )
        #expect(
            zhFrontmost == """
            #2 Finder · 屏幕左侧
            修改：（未填写备注）
            """
        )

        let enFrontmost = PromptComposer.composeSingleItem(
            fragment: screenRegionFragment,
            session: sessionWithApp,
            language: .en
        )
        #expect(
            enFrontmost == """
            #2 Finder · left side of the screen
            Change: (no note)
            """
        )

        let bareFragment = Fragment(
            sessionID: sessionWithoutApp.id,
            number: 1,
            createdAt: Date(timeIntervalSince1970: 1_700_000_003),
            rect: PixelRect(x: 10, y: 10, width: 20, height: 20),
            note: "",
            window: nil,
            region: nil,
            nearbyText: []
        )

        let zhUnknownFromSession = PromptComposer.composeSingleItem(
            fragment: bareFragment,
            session: sessionWithoutApp,
            language: .zhHans
        )
        #expect(
            zhUnknownFromSession == """
            #1 未知应用
            修改：（未填写备注）
            """
        )

        let enUnknownFromSession = PromptComposer.composeSingleItem(
            fragment: bareFragment,
            session: sessionWithoutApp,
            language: .en
        )
        #expect(
            enUnknownFromSession == """
            #1 Unknown app
            Change: (no note)
            """
        )

        let zhUnknownNilSession = PromptComposer.composeSingleItem(
            fragment: bareFragment,
            session: nil,
            language: .zhHans
        )
        #expect(
            zhUnknownNilSession == """
            #1 未知应用
            修改：（未填写备注）
            """
        )

        let enUnknownNilSession = PromptComposer.composeSingleItem(
            fragment: bareFragment,
            session: nil,
            language: .en
        )
        #expect(
            enUnknownNilSession == """
            #1 Unknown app
            Change: (no note)
            """
        )
    }
}
