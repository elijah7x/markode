import AppUpdateKit
import Foundation
import Testing

@Suite
struct ReleaseNotesDigestTests {
    @Test
    func matchesInstalledVersionGuardsAgainstStaleNotices() throws {
        let installed = try #require(AppVersion(version: "0.2.0", build: "10"))
        #expect(ReleaseNotesDigest.matchesInstalledVersion("0.2.0 (10)", installed: installed))
        #expect(ReleaseNotesDigest.matchesInstalledVersion("v0.2.0", installed: installed))
        #expect(!ReleaseNotesDigest.matchesInstalledVersion("0.1.0 (8)", installed: installed))
        #expect(!ReleaseNotesDigest.matchesInstalledVersion("0.2.0 (9)", installed: installed))
        #expect(!ReleaseNotesDigest.matchesInstalledVersion("0.2.0-preview.1 (10)", installed: installed))
        #expect(!ReleaseNotesDigest.matchesInstalledVersion("", installed: installed))

        let prerelease = try #require(AppVersion(version: "0.3.0-preview.2", build: "14"))
        #expect(ReleaseNotesDigest.matchesInstalledVersion("0.3.0-preview.2 (14)", installed: prerelease))
        #expect(!ReleaseNotesDigest.matchesInstalledVersion("0.3.0-preview.1 (13)", installed: prerelease))

        #expect(
            ReleaseNotesDigest.matchesInstalledVersion("0.2.0 (10)", installed: nil, fallbackVersionText: "0.2.0")
        )
        #expect(
            !ReleaseNotesDigest.matchesInstalledVersion("0.1.0 (8)", installed: nil, fallbackVersionText: "0.2.0")
        )
    }

    @Test
    func categoryIdentifiersAndDigestHelpers() {
        #expect(ReleaseNoteCategory.allCases == [.newFeatures, .refinements, .bugFixes])
        for category in ReleaseNoteCategory.allCases {
            #expect(category.id == category.rawValue)
        }

        let empty = ReleaseNotesDigest(sections: [])
        #expect(empty.isEmpty)
        #expect(!empty.isStructuredOnly)
        #expect(empty.totalBulletCount == 0)
        #expect(empty.section(for: .newFeatures) == nil)
        #expect(empty.bullets(for: .newFeatures) == [])
        #expect(empty.count(for: .newFeatures) == 0)

        let digest = ReleaseNotesDigest(sections: [
            ReleaseNotesDigest.Section(category: .newFeatures, bullets: ["Update channels", "Bilingual notes"]),
            ReleaseNotesDigest.Section(category: .bugFixes, bullets: ["Fix retry"]),
        ])
        #expect(!digest.isEmpty)
        #expect(digest.isStructuredOnly)
        #expect(digest.totalBulletCount == 3)
        #expect(digest.section(for: .newFeatures)?.id == .newFeatures)
        #expect(digest.bullets(for: .newFeatures) == ["Update channels", "Bilingual notes"])
        #expect(digest.count(for: .newFeatures) == 2)
        #expect(digest.section(for: .refinements) == nil)
        #expect(digest.bullets(for: .refinements) == [])
        #expect(digest.count(for: .bugFixes) == 1)
    }

    @Test
    func bilingualSelectionEnglishAndChinese() {
        let releaseNotes = """
        ## English

        ### New Features
        - Add native update channels

        ### Bug Fixes
        - Fix cache bypass on manual update checks

        ## 简体中文

        ### 新功能
        - 新增原生多通道更新检查

        ### 问题修复
        - 修复手动检查更新时的缓存绕过问题

        ## Thanks
        - Everyone who reported bugs
        """

        #expect(ReleaseNotesDigest.hasChineseSection(releaseNotes))

        let english = ReleaseNotesDigest.selectedNotes(releaseNotes, languageCode: "en-US")
        #expect(english?.contains("Add native update channels") == true)
        #expect(english?.contains("新增原生多通道更新检查") == false)
        #expect(english?.contains("Everyone who reported bugs") == false)

        let chinese = ReleaseNotesDigest.selectedNotes(releaseNotes, languageCode: "zh-Hans")
        #expect(chinese?.contains("新增原生多通道更新检查") == true)
        #expect(chinese?.contains("Add native update channels") == false)
        #expect(chinese?.contains("Everyone who reported bugs") == false)

        #expect(ReleaseNotesDigest.selectedNotes(releaseNotes, languageCode: "ZH-CN") == chinese)

        let parsedZH = ReleaseNotesDigest.parse(chinese)
        #expect(parsedZH.sections.map(\.category) == [.newFeatures, .bugFixes])
        #expect(parsedZH.bullets(for: .newFeatures) == ["新增原生多通道更新检查"])
        #expect(parsedZH.bullets(for: .bugFixes) == ["修复手动检查更新时的缓存绕过问题"])

        // Level-3 language headings as used inside CHANGELOG.md entries.
        let changelogEntryBody = """
        ### English

        #### Refinements
        - Polish capture tray controls

        ### 简体中文

        #### 优化改进
        - 优化捕获托盘交互细节

        ### 鸣谢
        - 社区反馈者
        """

        #expect(ReleaseNotesDigest.hasChineseSection(changelogEntryBody))
        let zhBody = ReleaseNotesDigest.selectedNotes(changelogEntryBody, languageCode: "zh")
        #expect(zhBody?.contains("优化捕获托盘交互细节") == true)
        #expect(zhBody?.contains("社区反馈者") == false)
        #expect(zhBody?.contains("Polish capture tray controls") == false)
    }

    @Test
    func emptyOrHeadingOnlyChineseFallsBackToEnglish() {
        let emptyChinese = """
        ## English

        ### New Features
        - Added update channels

        ## 简体中文

        ## Thanks
        - Beta testers
        """

        #expect(!ReleaseNotesDigest.hasChineseSection(emptyChinese))
        #expect(
            ReleaseNotesDigest.selectedNotes(emptyChinese, languageCode: "zh-Hans")
                == "### New Features\n- Added update channels"
        )

        let headingOnlyChinese = """
        ### English

        #### Bug Fixes
        - Fixed pending digest retry

        ### 简体中文

        #### 新功能

        #### 优化改进

        ---

        ### 鸣谢
        - 测试者
        """

        #expect(!ReleaseNotesDigest.hasChineseSection(headingOnlyChinese))
        #expect(
            ReleaseNotesDigest.selectedNotes(headingOnlyChinese, languageCode: "zh-CN")
                == "#### Bug Fixes\n- Fixed pending digest retry"
        )
    }

    @Test
    func selectedNotesHandlesNilEmptyMonolingualAndChineseOnly() {
        #expect(!ReleaseNotesDigest.hasChineseSection(nil))
        #expect(!ReleaseNotesDigest.hasChineseSection("   \n  "))
        #expect(ReleaseNotesDigest.selectedNotes(nil, languageCode: "en") == nil)
        #expect(ReleaseNotesDigest.selectedNotes("  \n\t  ", languageCode: "zh-Hans") == nil)

        let monolingual = """
        ### Added
        - Local-only mode
        """
        #expect(!ReleaseNotesDigest.hasChineseSection(monolingual))
        #expect(ReleaseNotesDigest.selectedNotes(monolingual, languageCode: "en") == monolingual)
        #expect(ReleaseNotesDigest.selectedNotes(monolingual, languageCode: "zh-Hans") == monolingual)

        let chineseOnly = """
        ## 简体中文

        ### 新功能
        - 仅中文更新说明
        """
        #expect(ReleaseNotesDigest.hasChineseSection(chineseOnly))
        #expect(
            ReleaseNotesDigest.selectedNotes(chineseOnly, languageCode: "zh-Hans")
                == "### 新功能\n- 仅中文更新说明"
        )
        #expect(ReleaseNotesDigest.selectedNotes(chineseOnly, languageCode: "en") == chineseOnly)
    }

    @Test
    func keepAChangelogHeadingsMarkdownCleaningAndDeduplication() {
        let notes = """
        ### Fixed
        - Fixed **retry** on pending `SHA-256` digest ([ADR-0004](docs/decisions/0004.md))
        - fixed **retry** on pending `sha-256` digest ([ADR-0004](https://example.com/adr))

        ### Removed
        - Retired legacy icon script

        ### Changed
        - Refined tray spacing

        ### Added
        - Preserved [v2] bracket label and [**`MarkodeCore`**](https://example.com) parser
        -
        - ****
        - []()
        """

        let digest = ReleaseNotesDigest.parse(notes)
        #expect(digest.sections.map(\.category) == [.newFeatures, .refinements, .bugFixes])
        #expect(digest.bullets(for: .newFeatures) == ["Preserved [v2] bracket label and MarkodeCore parser"])
        #expect(digest.bullets(for: .refinements) == ["Retired legacy icon script", "Refined tray spacing"])
        #expect(digest.bullets(for: .bugFixes) == ["Fixed retry on pending SHA-256 digest (ADR-0004)"])
        #expect(digest.isStructuredOnly)
    }

    @Test
    func bareBoldColonsBulletMarkersAndMarkodeMetadataHeading() {
        let structuredWithMarkodeHeading = """
        ## Markode 0.2.0

        New:
        - Hyphen item
        – En-dash item

        **Improvements:**
        — Em-dash item
        * Asterisk item

        **Bugs**:
        • Bullet dot item

        ### Thanks
        - @tester
        """

        let cleanDigest = ReleaseNotesDigest.parse(structuredWithMarkodeHeading)
        #expect(cleanDigest.bullets(for: .newFeatures) == ["Hyphen item", "En-dash item"])
        #expect(cleanDigest.bullets(for: .refinements) == ["Em-dash item", "Asterisk item"])
        #expect(cleanDigest.bullets(for: .bugFixes) == ["Bullet dot item"])
        #expect(!cleanDigest.hasUnparsedContent)
        #expect(cleanDigest.isStructuredOnly)

        let chineseNotes = """
        新增：
        - 第一项功能

        **优化：**
        • 调整设置字号

        修复：
        - 修正托盘位置
        """
        let chineseDigest = ReleaseNotesDigest.parse(chineseNotes)
        #expect(chineseDigest.bullets(for: .newFeatures) == ["第一项功能"])
        #expect(chineseDigest.bullets(for: .refinements) == ["调整设置字号"])
        #expect(chineseDigest.bullets(for: .bugFixes) == ["修正托盘位置"])

        // Unrecognized sections or stray prose mark hasUnparsedContent.
        let mixedNotes = """
        Requires macOS 15 or later.

        ### Highlights
        - Major update.

        ### Bug Fixes
        - Fixed launch issue.
        """
        let mixedDigest = ReleaseNotesDigest.parse(mixedNotes)
        #expect(mixedDigest.bullets(for: .bugFixes) == ["Fixed launch issue."])
        #expect(mixedDigest.hasUnparsedContent)
        #expect(!mixedDigest.isStructuredOnly)
    }

    @Test
    func parseChangelogSkipsUnreleasedEmptyBodiesAndMatchesVersions() throws {
        let changelog = """
        # Changelog

        ## [Unreleased]

        ### English
        #### New Features
        - Work in progress

        ## [0.2.0] - 2026-12-07

        ### English
        #### New Features
        - Stable 0.2.0

        ### 简体中文
        #### 新功能
        - 0.2.0 正式版

        ## [0.2.0-preview.1] - 2026-12-06

        ### New Features
        - First preview

        ## [0.2.0-beta.2] - 2026-12-05

        ### Bug Fixes
        - Beta fix

        ## [0.1.1] - 2026-12-04

        ## [0.1.0]

        ### Added
        - Initial Markode release
        """

        let entries = ReleaseNotesDigest.parseChangelog(changelog)
        #expect(entries.map(\.versionText) == [
            "0.2.0",
            "0.2.0-preview.1",
            "0.2.0-beta.2",
            "0.1.0",
        ])

        let expectedStable = try #require(AppVersion(string: "0.2.0"))
        let expectedPreview = try #require(AppVersion(string: "0.2.0-preview.1"))
        let expectedBeta = try #require(AppVersion(string: "0.2.0-beta.2"))

        #expect(entries[0].version == expectedStable)
        #expect(entries[0].version.channel == .stable)
        #expect(ReleaseNotesDigest.hasChineseSection(entries[0].body))

        #expect(entries[1].version == expectedPreview)
        #expect(entries[1].version.channel == .preview)

        #expect(entries[2].version == expectedBeta)
        #expect(entries[2].version.channel == .beta)

        #expect(entries[3].body == "### Added\n- Initial Markode release")

        // CRLF line endings parse identically.
        let crlfEntries = ReleaseNotesDigest.parseChangelog(changelog.replacingOccurrences(of: "\n", with: "\r\n"))
        #expect(crlfEntries == entries)

        // entry(forVersionText:in:) matching with and without build suffix and v prefix.
        #expect(ReleaseNotesDigest.entry(forVersionText: "0.2.0", in: changelog)?.versionText == "0.2.0")
        #expect(ReleaseNotesDigest.entry(forVersionText: "0.2.0 (20)", in: changelog)?.versionText == "0.2.0")
        #expect(ReleaseNotesDigest.entry(forVersionText: "v0.2.0 (20)", in: changelog)?.versionText == "0.2.0")
        #expect(ReleaseNotesDigest.entry(forVersionText: "V0.2 (20)", in: changelog)?.versionText == "0.2.0")
        #expect(
            ReleaseNotesDigest.entry(forVersionText: "0.2.0-preview.1 (18)", in: changelog)?.versionText
                == "0.2.0-preview.1"
        )
        #expect(
            ReleaseNotesDigest.entry(forVersionText: "v0.2.0-PREVIEW.1 (18)", in: changelog)?.versionText
                == "0.2.0-preview.1"
        )
        #expect(ReleaseNotesDigest.entry(forVersionText: "Unreleased", in: changelog) == nil)
        #expect(ReleaseNotesDigest.entry(forVersionText: "0.9.0 (99)", in: changelog) == nil)
    }

    @Test
    func resolvedNotesPrefersBundledChineseWhenRemoteIsEnglishOnly() {
        let englishOnlyRemote = """
        ### New Features
        - Remote English feature
        """

        let bilingualRemote = """
        ## English

        ### New Features
        - Remote English feature

        ## 简体中文

        ### 新功能
        - 远端中文功能
        """

        let bundledChangelog = """
        ## [0.2.0] - 2026-12-07

        ### English

        #### New Features
        - Bundled English feature

        ### 简体中文

        #### 新功能
        - 内置中文功能

        ## [0.1.0] - 2026-12-01

        ### Added
        - Legacy English-only bundled entry
        """

        #expect(
            ReleaseNotesDigest.resolvedNotes(
                remoteNotes: englishOnlyRemote,
                bundledChangelog: bundledChangelog,
                versionText: "0.2.0 (20)",
                languageCode: "zh-Hans"
            ) == "#### 新功能\n- 内置中文功能"
        )
        #expect(
            ReleaseNotesDigest.resolvedNotes(
                remoteNotes: englishOnlyRemote,
                bundledChangelog: bundledChangelog,
                versionText: "0.2.0 (20)",
                languageCode: "en"
            ) == "### New Features\n- Remote English feature"
        )
        #expect(
            ReleaseNotesDigest.resolvedNotes(
                remoteNotes: bilingualRemote,
                bundledChangelog: bundledChangelog,
                versionText: "0.2.0 (20)",
                languageCode: "zh-CN"
            ) == "### 新功能\n- 远端中文功能"
        )
        #expect(
            ReleaseNotesDigest.resolvedNotes(
                remoteNotes: englishOnlyRemote,
                bundledChangelog: bundledChangelog,
                versionText: "0.1.0 (10)",
                languageCode: "zh-Hans"
            ) == "### New Features\n- Remote English feature"
        )
        #expect(
            ReleaseNotesDigest.resolvedNotes(
                remoteNotes: nil,
                bundledChangelog: bundledChangelog,
                versionText: "0.2.0 (20)",
                languageCode: "en"
            ) == "#### New Features\n- Bundled English feature"
        )
        #expect(
            ReleaseNotesDigest.resolvedNotes(
                remoteNotes: nil,
                bundledChangelog: bundledChangelog,
                versionText: "0.9.0 (99)",
                languageCode: "zh-Hans"
            ) == nil
        )
    }
}
