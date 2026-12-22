import Foundation

public enum PromptLanguage: String, Codable, Sendable, CaseIterable {
    case zhHans = "zh-Hans"
    case en

    /// .zhHans when the first entry starts with "zh"; otherwise (and for an empty list) .en.
    public static func preferred(
        from languages: [String] = Locale.preferredLanguages
    ) -> PromptLanguage {
        guard let first = languages.first, first.lowercased().hasPrefix("zh") else {
            return .en
        }
        return .zhHans
    }
}

public enum PromptComposer {
    public static func compose(
        plan: DeliveryPlan,
        bundleDirectory: URL,
        language: PromptLanguage
    ) -> String {
        var sessionByID: [UUID: CaptureSession] = [:]
        for session in plan.sessions where sessionByID[session.id] == nil {
            sessionByID[session.id] = session
        }

        var blocks: [[String]] = []
        blocks.append([headerLine(count: plan.items.count, language: language)])

        for item in plan.items {
            let session = sessionByID[item.fragment.sessionID]
            blocks.append(itemBlock(item: item, session: session, language: language))
        }

        let attached = plan.attachedImages
        let unattached = plan.images.filter { !$0.attached }

        if !attached.isEmpty {
            var lines: [String] = [
                language == .zhHans ? "附图（按顺序）：" : "Attached images, in order:",
            ]
            for (idx, image) in attached.enumerated() {
                lines.append(attachedImageLine(index: idx + 1, image: image, language: language))
            }
            blocks.append(lines)
        }

        if !unattached.isEmpty {
            let heading: String
            switch (language, attached.isEmpty) {
            case (.zhHans, false):
                heading = "未附上的图片（需要时直接读取）："
            case (.zhHans, true):
                heading = "截图（请直接读取）："
            case (.en, false):
                heading = "Images not attached (read them directly if needed):"
            case (.en, true):
                heading = "Screenshots (read them directly):"
            }
            var lines: [String] = [heading]
            for image in unattached {
                let imageURL = bundleDirectory.appendingPathComponent(
                    image.fileName,
                    isDirectory: false
                )
                lines.append(
                    unattachedImageLine(image: image, fileURL: imageURL, language: language)
                )
            }
            blocks.append(lines)
        }

        let manifestPath = bundleDirectory
            .appendingPathComponent("manifest.json", isDirectory: false)
            .path
        let manifestLine = language == .zhHans
            ? "完整标注包：`\(manifestPath)`"
            : "Full bundle: `\(manifestPath)`"
        blocks.append([manifestLine])

        return blocks.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    public static func composeDraft(
        plan: DeliveryPlan,
        detailsURL: URL,
        language: PromptLanguage
    ) -> String {
        let n = plan.items.count
        var lines: [String] = []
        lines.reserveCapacity(n + 2)

        switch language {
        case .zhHans:
            lines.append("请按下面 \(n) 处界面标注修改，编号对应截图中的蓝框：")
        case .en:
            if n == 1 {
                lines.append("Please make this UI change. The number matches the blue box in the screenshots:")
            } else {
                lines.append("Please make these \(n) UI changes. Numbers match the blue boxes in the screenshots:")
            }
        }

        for item in plan.items {
            lines.append(
                formatDraftNote(
                    item.fragment.note,
                    itemNumber: item.number,
                    language: language
                )
            )
        }

        let k = plan.attachedImages.count
        let path = detailsURL.path
        switch language {
        case .zhHans:
            if k > 0 {
                lines.append("附图 \(k) 张；每张图的内容、窗口与位置、框内文字和全部图片路径见：`\(path)`")
            } else {
                lines.append("截图未附上；窗口与位置、框内文字和全部图片路径见：`\(path)`")
            }
        case .en:
            if k == 0 {
                lines.append("Screenshots aren't attached. Windows, positions, text in the marked area and all image paths: `\(path)`")
            } else if k == 1 {
                lines.append("1 image attached. What it shows, windows, positions, text in the marked area and all image paths: `\(path)`")
            } else {
                lines.append("\(k) images attached. What each shows, windows, positions, text in the marked area and all image paths: `\(path)`")
            }
        }

        return lines.joined(separator: "\n")
    }

    public static func composeSingleItem(
        fragment: Fragment,
        session: CaptureSession?,
        language: PromptLanguage
    ) -> String {
        let item = DeliveryItem(number: fragment.number, fragment: fragment)
        return itemBlock(item: item, session: session, language: language).joined(separator: "\n")
    }

    private static func sanitized(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var result = ""
        for scalar in normalized.unicodeScalars {
            if scalar != "\n" && scalar.properties.generalCategory == .control {
                result.append(" ")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func formatDraftNote(
        _ rawNote: String,
        itemNumber: Int,
        language: PromptLanguage
    ) -> String {
        var rawLines = sanitized(rawNote)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var s = String(line)
                while let last = s.last, last == " " || last == "\t" {
                    s.removeLast()
                }
                return s
            }

        while rawLines.first?.isEmpty == true {
            rawLines.removeFirst()
        }
        while rawLines.last?.isEmpty == true {
            rawLines.removeLast()
        }

        let prefix = "#\(itemNumber) "
        guard !rawLines.isEmpty else {
            let placeholder = language == .zhHans
                ? "（未填写备注，见截图）"
                : "(no note; see the screenshot)"
            return prefix + placeholder
        }

        if rawLines.count == 1 {
            let single = rawLines[0].drop { $0 == " " || $0 == "\t" }
            return prefix + single
        }

        let nonEmpty = rawLines.filter { !$0.isEmpty }
        let commonDrop = nonEmpty.map { $0.prefix { $0 == " " }.count }.min() ?? 0

        let continuationIndent = String(repeating: " ", count: prefix.count)
        return rawLines.enumerated().map { index, line in
            guard !line.isEmpty else { return "" }
            let dedented = String(line.dropFirst(commonDrop))
            return index == 0 ? (prefix + dedented) : (continuationIndent + dedented)
        }.joined(separator: "\n")
    }

    static func appDisplayName(
        for fragment: Fragment,
        session: CaptureSession?,
        language: PromptLanguage
    ) -> String {
        if let windowApp = fragment.window?.appName, !windowApp.isEmpty {
            return windowApp
        }
        if let frontApp = session?.frontmostApp?.name, !frontApp.isEmpty {
            return frontApp
        }
        return language == .zhHans ? "未知应用" : "Unknown app"
    }

    private static func headerLine(count: Int, language: PromptLanguage) -> String {
        switch language {
        case .zhHans:
            return "请按下面 \(count) 处界面标注修改。编号对应截图里的蓝框编号。"
        case .en:
            if count == 1 {
                return "Please make this UI change. The number matches the numbered blue box in the screenshots."
            }
            return "Please make these \(count) UI changes. Numbers match the numbered blue boxes in the screenshots."
        }
    }

    private static func itemBlock(
        item: DeliveryItem,
        session: CaptureSession?,
        language: PromptLanguage
    ) -> [String] {
        let fragment = item.fragment
        let app = appDisplayName(for: fragment, session: session, language: language)

        let titleSegment: String
        if let rawTitle = (fragment.window?.title).map(sanitized), !rawTitle.isEmpty {
            titleSegment = language == .zhHans ? "「\(rawTitle)」" : " — “\(rawTitle)”"
        } else {
            titleSegment = ""
        }

        let regionSegment: String
        if let region = fragment.region {
            let cell = regionCellName(region, language: language)
            let hasWindow = fragment.window != nil
            switch language {
            case .zhHans:
                regionSegment = hasWindow ? " · 窗口\(cell)" : " · 屏幕\(cell)"
            case .en:
                regionSegment = hasWindow ? " · \(cell) of the window" : " · \(cell) of the screen"
            }
        } else {
            regionSegment = ""
        }

        var lines: [String] = ["#\(item.number) \(app)\(titleSegment)\(regionSegment)"]

        let nearby = fragment.nearbyText.prefix(4).map(sanitized)
        if !nearby.isEmpty {
            switch language {
            case .zhHans:
                lines.append("框内文字：\(nearby.joined(separator: "｜"))")
            case .en:
                lines.append("Text in the marked area: \(nearby.joined(separator: " | "))")
            }
        }

        let trimmedNote = sanitized(fragment.note).trimmingCharacters(in: .whitespacesAndNewlines)
        switch language {
        case .zhHans:
            let noteText = trimmedNote.isEmpty ? "（未填写备注）" : trimmedNote
            lines.append("修改：\(noteText)")
        case .en:
            let noteText = trimmedNote.isEmpty ? "(no note)" : trimmedNote
            lines.append("Change: \(noteText)")
        }

        return lines
    }

    private static func regionCellName(
        _ region: RegionHint,
        language: PromptLanguage
    ) -> String {
        switch (language, region) {
        case (.zhHans, .topLeft): return "左上"
        case (.zhHans, .top): return "顶部"
        case (.zhHans, .topRight): return "右上"
        case (.zhHans, .left): return "左侧"
        case (.zhHans, .center): return "中部"
        case (.zhHans, .right): return "右侧"
        case (.zhHans, .bottomLeft): return "左下"
        case (.zhHans, .bottom): return "底部"
        case (.zhHans, .bottomRight): return "右下"
        case (.en, .topLeft): return "top-left"
        case (.en, .top): return "top"
        case (.en, .topRight): return "top-right"
        case (.en, .left): return "left side"
        case (.en, .center): return "center"
        case (.en, .right): return "right side"
        case (.en, .bottomLeft): return "bottom-left"
        case (.en, .bottom): return "bottom"
        case (.en, .bottomRight): return "bottom-right"
        }
    }

    private static func formatNumbers(_ numbers: [Int], language: PromptLanguage) -> String {
        guard let first = numbers.first else { return "" }
        if numbers.count == 1 {
            return "#\(first)"
        }
        let isContiguous = zip(numbers, numbers.dropFirst()).allSatisfy { $1 == $0 + 1 }
        if isContiguous, let last = numbers.last {
            return "#\(first)–#\(last)"
        }
        let separator = language == .zhHans ? "、" : ", "
        return numbers.map { "#\($0)" }.joined(separator: separator)
    }

    private static func attachedImageLine(
        index: Int,
        image: DeliveryImage,
        language: PromptLanguage
    ) -> String {
        let nums = formatNumbers(image.numbers, language: language)
        switch (language, image.kind) {
        case (.zhHans, .overview):
            return "\(index). 定位图：\(nums) 在屏幕上的位置"
        case (.zhHans, .crop):
            return "\(index). \(nums) 局部原图"
        case (.zhHans, .sheet):
            return "\(index). \(nums) 局部原图合集"
        case (.en, .overview):
            return "\(index). Overview: where \(nums) are on screen"
        case (.en, .crop):
            return "\(index). Close-up of \(nums)"
        case (.en, .sheet):
            return "\(index). Close-ups of \(nums) on one sheet"
        }
    }

    private static func unattachedImageLine(
        image: DeliveryImage,
        fileURL: URL,
        language: PromptLanguage
    ) -> String {
        let nums = formatNumbers(image.numbers, language: language)
        let path = fileURL.path
        switch (language, image.kind) {
        case (.zhHans, .overview):
            return "- 定位图 \(nums)：`\(path)`"
        case (.zhHans, .crop):
            return "- \(nums) 局部原图：`\(path)`"
        case (.zhHans, .sheet):
            return "- \(nums) 局部原图合集：`\(path)`"
        case (.en, .overview):
            return "- Overview \(nums): `\(path)`"
        case (.en, .crop):
            return "- Close-up of \(nums): `\(path)`"
        case (.en, .sheet):
            return "- Close-ups of \(nums) on one sheet: `\(path)`"
        }
    }
}
