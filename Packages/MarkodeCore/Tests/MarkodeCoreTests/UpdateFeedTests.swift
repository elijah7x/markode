import AppUpdateKit
import Foundation
import Testing

private extension UpdateChannel {
    static let defaultsKey = UpdateDefaultsKeys.prefixed("markode").channel
}

private extension GitHubReleasesFeedParser {
    static func parseAssetName(_ name: String) -> (version: String, build: String, appVersion: AppVersion)? {
        parseAssetName(name, assetPrefix: "Markode")
    }

    static func parse(
        data: Data,
        defaultMinimumSystemVersion: String = "15.0",
        allowedDownloadHosts: Set<String>,
        channel: UpdateChannel = .stable
    ) throws -> GitHubReleasesParseResult {
        try parse(
            data: data,
            assetPrefix: "Markode",
            defaultMinimumSystemVersion: defaultMinimumSystemVersion,
            allowedDownloadHosts: allowedDownloadHosts,
            channel: channel
        )
    }

    static func parse(
        releases: [GitHubRelease],
        defaultMinimumSystemVersion: String = "15.0",
        allowedDownloadHosts: Set<String>,
        channel: UpdateChannel = .stable
    ) -> GitHubReleasesParseResult {
        parse(
            releases: releases,
            assetPrefix: "Markode",
            defaultMinimumSystemVersion: defaultMinimumSystemVersion,
            allowedDownloadHosts: allowedDownloadHosts,
            channel: channel
        )
    }
}

@Suite
struct UpdateFeedTests {
    private let allowedHosts: Set<String> = ["updates.example.com", "cdn.example.net"]
    private let system15 = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
    private let validHashA = String(repeating: "a", count: 64)
    private let validHashB = String(repeating: "b", count: 64)

    @Test
    func updateChannelOrderResolutionAndInclusion() {
        #expect(UpdateChannel.allCases == [.stable, .preview, .beta])
        #expect(UpdateChannel.defaultsKey == "markode.updateChannel")
        for channel in UpdateChannel.allCases {
            #expect(channel.id == channel.rawValue)
        }

        #expect(UpdateChannel.resolved(from: nil) == .stable)
        #expect(UpdateChannel.resolved(from: "") == .stable)
        #expect(UpdateChannel.resolved(from: nil, fallback: .preview) == .preview)
        #expect(UpdateChannel.resolved(from: nil, fallback: .beta) == .beta)
        #expect(UpdateChannel.resolved(from: "stable", fallback: .preview) == .stable)
        #expect(UpdateChannel.resolved(from: "stable") == .stable)
        #expect(UpdateChannel.resolved(from: "preview") == .preview)
        #expect(UpdateChannel.resolved(from: "beta") == .beta)
        #expect(UpdateChannel.resolved(from: "nightly") == .stable)
        #expect(UpdateChannel.resolved(from: "nightly", fallback: .beta) == .beta)
        #expect(UpdateChannel.resolved(from: "BETA") == .stable)

        #expect(UpdateChannel.stable.includes(.stable))
        #expect(!UpdateChannel.stable.includes(.preview))
        #expect(!UpdateChannel.stable.includes(.beta))

        #expect(UpdateChannel.preview.includes(.stable))
        #expect(UpdateChannel.preview.includes(.preview))
        #expect(!UpdateChannel.preview.includes(.beta))

        #expect(UpdateChannel.beta.includes(.stable))
        #expect(UpdateChannel.beta.includes(.preview))
        #expect(UpdateChannel.beta.includes(.beta))
    }

    @Test
    func appVersionParsingDescriptionAndPrereleaseValidation() throws {
        let plain = try #require(AppVersion(version: "0.1.0", build: "29"))
        #expect(plain.marketing == [0, 1, 0])
        #expect(plain.prerelease == [])
        #expect(plain.build == 29)
        #expect(!plain.isPrerelease)
        #expect(plain.numericVersionString == "0.1.0")
        #expect(plain.releaseVersionString == "0.1.0")
        #expect(plain.description == "0.1.0 (29)")
        #expect(plain.channel == .stable)

        #expect(AppVersion(version: "v0.1.0", build: "29") == plain)
        #expect(AppVersion(version: "V0.1.0", build: "29") == plain)

        let fromString = try #require(AppVersion(string: "0.2.0-preview.1"))
        #expect(fromString == AppVersion(version: "0.2.0-preview.1", build: "0"))
        #expect(fromString.channel == .preview)

        let preview = try #require(AppVersion(version: "v0.6.0-preview.1", build: "40"))
        #expect(preview.marketing == [0, 6, 0])
        #expect(preview.prerelease == ["preview", "1"])
        #expect(preview.build == 40)
        #expect(preview.isPrerelease)
        #expect(preview.numericVersionString == "0.6.0")
        #expect(preview.releaseVersionString == "0.6.0-preview.1")
        #expect(preview.description == "0.6.0-preview.1 (40)")
        #expect(preview.channel == .preview)

        let upperBeta = try #require(AppVersion(version: " 0.6.0-BETA.3 ", build: " 42 "))
        #expect(upperBeta.prerelease == ["BETA", "3"])
        #expect(upperBeta.build == 42)
        #expect(upperBeta.channel == .beta)

        // Valid SemVer prereleases that do not map to a supported channel.
        for unsupported in [
            "0.6.0-beta.0",
            "0.6.0-beta",
            "0.6.0-beta.1.2",
            "0.6.0-beta-1",
            "0.6.0-alpha.1",
            "0.6.0-rc.1",
            "0.6.0-01a",
        ] {
            let parsed = try #require(AppVersion(version: unsupported, build: "1"))
            #expect(parsed.channel == nil)
        }

        // Malformed versions and builds must be rejected.
        #expect(AppVersion(version: "", build: "1") == nil)
        #expect(AppVersion(version: "0..1", build: "1") == nil)
        #expect(AppVersion(version: "0.1.", build: "1") == nil)
        #expect(AppVersion(version: "vv0.1.0", build: "1") == nil)
        #expect(AppVersion(version: "0.1.0", build: "") == nil)
        #expect(AppVersion(version: "0.1.0", build: "29a") == nil)
        #expect(AppVersion(version: "0.1.0", build: "-1") == nil)
        #expect(AppVersion(version: "0.6.0-", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-.beta.1", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-beta.1.", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-beta..1", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-beta.01", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-preview.01", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-00.beta", build: "1") == nil)
        #expect(AppVersion(version: "01.0.0", build: "1") == nil)
        #expect(AppVersion(version: "0.01.0", build: "1") == nil)
        #expect(AppVersion(version: "0.1.00", build: "1") == nil)
        #expect(AppVersion(version: "0.06.0-preview.1", build: "1") == nil)
        #expect(AppVersion(version: "0.06.0-beta.1", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-beta_1", build: "1") == nil)
        #expect(AppVersion(version: "0.6.0-beta.1+meta", build: "1") == nil)
        #expect(AppVersion(version: "-beta.1", build: "1") == nil)

        // Equality and hashing normalize trailing zero marketing components.
        let shortBeta = try #require(AppVersion(version: "0.6-beta.1", build: "10"))
        let fullBeta = try #require(AppVersion(version: "0.6.0-beta.1", build: "10"))
        #expect(shortBeta == fullBeta)
        #expect(Set([shortBeta, fullBeta]).count == 1)
        #expect(fullBeta != AppVersion(version: "0.6.0-beta.2", build: "10"))
        #expect(fullBeta != AppVersion(version: "0.6.0", build: "10"))
        #expect(fullBeta != AppVersion(version: "0.6.0-Beta.1", build: "10"))
    }

    @Test
    func appVersionSemVerPrereleaseOrderingAndNoDowngrade() throws {
        let beta1HighBuild = try #require(AppVersion(version: "0.6.0-beta.1", build: "999"))
        let preview1LowBuild = try #require(AppVersion(version: "0.6.0-preview.1", build: "1"))
        let stableLowBuild = try #require(AppVersion(version: "0.6.0", build: "1"))

        // beta < preview < stable regardless of build number.
        #expect(beta1HighBuild < preview1LowBuild)
        #expect(preview1LowBuild < stableLowBuild)
        #expect(beta1HighBuild < stableLowBuild)

        // Numeric prerelease identifiers compare numerically, not lexicographically.
        let beta2 = try #require(AppVersion(version: "0.6.0-beta.2", build: "100"))
        let beta10 = try #require(AppVersion(version: "0.6.0-beta.10", build: "1"))
        #expect(beta2 < beta10)

        // Build number breaks ties when marketing and prerelease are identical.
        let beta1Build40 = try #require(AppVersion(version: "0.6.0-beta.1", build: "40"))
        let beta1Build41 = try #require(AppVersion(version: "0.6.0-beta.1", build: "41"))
        #expect(beta1Build40 < beta1Build41)

        // SemVer identifier precedence rules: numeric < non-numeric, fewer < more, ASCII order.
        let numericID = try #require(AppVersion(version: "0.6.0-1", build: "10"))
        let nonNumericID = try #require(AppVersion(version: "0.6.0-alpha", build: "1"))
        let moreIDs = try #require(AppVersion(version: "0.6.0-alpha.1", build: "1"))
        let upperBeta = try #require(AppVersion(version: "0.6.0-Beta.1", build: "10"))
        let lowerBeta = try #require(AppVersion(version: "0.6.0-beta.1", build: "1"))
        #expect(numericID < nonNumericID)
        #expect(nonNumericID < moreIDs)
        #expect(upperBeta < lowerBeta)

        // Next marketing prerelease is newer than previous stable, and versions never downgrade.
        let nextBeta = try #require(AppVersion(version: "0.6.1-beta.1", build: "1"))
        #expect(stableLowBuild < nextBeta)
        #expect(!beta1HighBuild.isEligibleUpdate(over: stableLowBuild, channel: .beta))
        #expect(!preview1LowBuild.isEligibleUpdate(over: stableLowBuild, channel: .beta))
        #expect(!stableLowBuild.isEligibleUpdate(over: stableLowBuild, channel: .stable))

        // Channel accumulation: stable < preview < beta.
        let current = try #require(AppVersion(version: "0.5.0", build: "39"))
        #expect(!beta1HighBuild.isEligibleUpdate(over: current, channel: .stable))
        #expect(!beta1HighBuild.isEligibleUpdate(over: current, channel: .preview))
        #expect(beta1HighBuild.isEligibleUpdate(over: current, channel: .beta))

        #expect(!preview1LowBuild.isEligibleUpdate(over: current, channel: .stable))
        #expect(preview1LowBuild.isEligibleUpdate(over: current, channel: .preview))
        #expect(preview1LowBuild.isEligibleUpdate(over: current, channel: .beta))

        // Switching down from prerelease to a strictly newer stable is allowed on every channel.
        #expect(stableLowBuild.isEligibleUpdate(over: preview1LowBuild, channel: .stable))
        #expect(stableLowBuild.isEligibleUpdate(over: preview1LowBuild, channel: .preview))
        #expect(stableLowBuild.isEligibleUpdate(over: preview1LowBuild, channel: .beta))

        // Switching from preview to older stable must never downgrade.
        #expect(!current.isEligibleUpdate(over: preview1LowBuild, channel: .stable))

        let rc = try #require(AppVersion(version: "0.6.0-rc.1", build: "1"))
        #expect(!rc.isEligibleUpdate(over: current, channel: .beta))

        #expect(AppVersion.releaseChannel(for: stableLowBuild, isGitHubPrerelease: false) == .stable)
        #expect(AppVersion.releaseChannel(for: stableLowBuild, isGitHubPrerelease: true) == nil)
        #expect(AppVersion.releaseChannel(for: preview1LowBuild, isGitHubPrerelease: true) == .preview)
        #expect(AppVersion.releaseChannel(for: preview1LowBuild, isGitHubPrerelease: false) == nil)
        #expect(AppVersion.releaseChannel(for: beta1HighBuild, isGitHubPrerelease: true) == .beta)
        #expect(AppVersion.releaseChannel(for: beta1HighBuild, isGitHubPrerelease: false) == nil)
        #expect(AppVersion.releaseChannel(for: rc, isGitHubPrerelease: true) == nil)
        #expect(AppVersion.releaseChannel(for: rc, isGitHubPrerelease: false) == nil)
    }

    @Test
    func symmetricGitHubPrereleaseChannelValidation() throws {
        let stable = try #require(AppVersion(version: "0.6.0", build: "40"))
        let preview = try #require(AppVersion(version: "0.6.0-preview.1", build: "41"))
        let beta = try #require(AppVersion(version: "0.6.0-beta.1", build: "42"))
        let unsupported = try #require(AppVersion(version: "0.6.0-rc.1", build: "43"))

        // All 6 (channel x Bool) combinations must match symmetrically.
        #expect(AppVersion.releaseChannel(for: stable, isGitHubPrerelease: false) == .stable)
        #expect(AppVersion.releaseChannel(for: stable, isGitHubPrerelease: true) == nil)
        #expect(AppVersion.releaseChannel(for: preview, isGitHubPrerelease: true) == .preview)
        #expect(AppVersion.releaseChannel(for: preview, isGitHubPrerelease: false) == nil)
        #expect(AppVersion.releaseChannel(for: beta, isGitHubPrerelease: true) == .beta)
        #expect(AppVersion.releaseChannel(for: beta, isGitHubPrerelease: false) == nil)

        // Unsupported prerelease labels are always rejected regardless of GitHub's flag.
        #expect(AppVersion.releaseChannel(for: unsupported, isGitHubPrerelease: false) == nil)
        #expect(AppVersion.releaseChannel(for: unsupported, isGitHubPrerelease: true) == nil)
    }

    @Test
    func appVersionFromBundleInfo() {
        #expect(
            AppVersion.fromBundleInfo(shortVersion: "0.2.0", releaseVersion: nil, build: "10")
                == AppVersion(version: "0.2.0", build: "10")
        )
        #expect(
            AppVersion.fromBundleInfo(shortVersion: "0.2.0", releaseVersion: "   ", build: "10")
                == AppVersion(version: "0.2.0", build: "10")
        )
        #expect(
            AppVersion.fromBundleInfo(
                shortVersion: "0.2.0",
                releaseVersion: "$(MARKODE_RELEASE_VERSION)",
                build: "10"
            ) == AppVersion(version: "0.2.0", build: "10")
        )

        let preview = AppVersion.fromBundleInfo(
            shortVersion: "0.2.0",
            releaseVersion: "0.2.0-preview.2",
            build: "11"
        )
        #expect(preview == AppVersion(version: "0.2.0-preview.2", build: "11"))
        #expect(preview?.channel == .preview)

        let normalizedMatch = AppVersion.fromBundleInfo(
            shortVersion: "0.2",
            releaseVersion: "0.2.0-beta.1",
            build: "12"
        )
        #expect(normalizedMatch == AppVersion(version: "0.2.0-beta.1", build: "12"))

        #expect(AppVersion.fromBundleInfo(shortVersion: "0.2.0", releaseVersion: "0.3.0-beta.1", build: "10") == nil)
        #expect(AppVersion.fromBundleInfo(shortVersion: "0.2.0-beta.1", releaseVersion: nil, build: "10") == nil)
        #expect(AppVersion.fromBundleInfo(shortVersion: "0.2.0", releaseVersion: "0.2.0-beta.01", build: "10") == nil)
        #expect(AppVersion.fromBundleInfo(shortVersion: nil, releaseVersion: "0.2.0", build: "10") == nil)
        #expect(AppVersion.fromBundleInfo(shortVersion: "0.2.0", releaseVersion: "0.2.0", build: nil) == nil)
    }

    @Test
    func decodeUpdateFeedAndChannelResolution() throws {
        let previewJSON = """
        {
          "schema_version": 1,
          "version": "0.2.0-preview.1",
          "build": "11",
          "minimum_system_version": "15.0",
          "download_url": "https://updates.example.com/Markode-0.2.0-preview.1-11.dmg",
          "sha256": "\(validHashA)",
          "size": 12345678,
          "notes": "## What's New\\n- Preview channel",
          "published_at": "2026-12-07T00:00:00Z",
          "channel": "preview"
        }
        """
        let previewFeed = try JSONDecoder().decode(UpdateFeed.self, from: Data(previewJSON.utf8))
        #expect(previewFeed.schemaVersion == 1)
        #expect(previewFeed.version == "0.2.0-preview.1")
        #expect(previewFeed.build == "11")
        #expect(previewFeed.minimumSystemVersion == "15.0")
        #expect(previewFeed.downloadURL.absoluteString == "https://updates.example.com/Markode-0.2.0-preview.1-11.dmg")
        #expect(previewFeed.sha256 == validHashA)
        #expect(previewFeed.size == 12_345_678)
        #expect(previewFeed.notes == "## What's New\n- Preview channel")
        #expect(previewFeed.publishedAt == "2026-12-07T00:00:00Z")
        #expect(previewFeed.channel == .preview)
        #expect(previewFeed.resolvedChannel == .preview)

        let minimalStableJSON = """
        {
          "schema_version": 1,
          "version": "v0.2.0",
          "build": "10",
          "minimum_system_version": "15.0",
          "download_url": "https://updates.example.com/Markode-0.2.0-10.dmg",
          "sha256": "\(validHashB)",
          "size": 1000,
          "notes": ""
        }
        """
        let minimal = try JSONDecoder().decode(UpdateFeed.self, from: Data(minimalStableJSON.utf8))
        #expect(minimal.publishedAt == nil)
        #expect(minimal.channel == nil)
        #expect(minimal.resolvedChannel == .stable)
        #expect(minimal.appVersion == AppVersion(version: "0.2.0", build: "10"))

        let mismatchedBetaAsStable = makeFeed(version: "0.2.0-beta.1", build: "12", channel: .stable)
        let mismatchedStableAsBeta = makeFeed(version: "0.2.0", build: "12", channel: .beta)
        #expect(mismatchedBetaAsStable.resolvedChannel == nil)
        #expect(mismatchedStableAsBeta.resolvedChannel == nil)
    }

    @Test
    func selectionValidationChannelAccumulationAndFailClosedConflicts() throws {
        let current = try #require(AppVersion(version: "0.1.0", build: "10"))

        // Rejects invalid schema, URL, port, SHA-256, size, OS requirement, or channel mismatch.
        let invalidFeeds = [
            makeFeed(schemaVersion: 2),
            makeFeed(version: "0.2.0-rc1"),
            makeFeed(build: "abc"),
            makeFeed(downloadURL: URL(string: "http://updates.example.com/Markode-0.2.0-10.dmg")!),
            makeFeed(downloadURL: URL(string: "https://untrusted.example.org/Markode-0.2.0-10.dmg")!),
            makeFeed(downloadURL: URL(string: "https://updates.example.com:8443/Markode-0.2.0-10.dmg")!),
            makeFeed(sha256: String(repeating: "A", count: 64)),
            makeFeed(sha256: String(repeating: "a", count: 63)),
            makeFeed(size: 0),
            makeFeed(size: -1),
            makeFeed(minimumSystemVersion: "15.1"),
            makeFeed(minimumSystemVersion: "16.0"),
            makeFeed(version: "0.2.0-beta.1", build: "12", channel: .stable),
        ]
        #expect(
            UpdateFeedSelection.newest(
                invalidFeeds,
                newerThan: current,
                channel: .beta,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == nil
        )

        // Explicit port 443 is allowed.
        let explicit443 = makeFeed(
            version: "0.2.0",
            build: "11",
            downloadURL: URL(string: "https://updates.example.com:443/Markode-0.2.0-11.dmg")!
        )
        #expect(
            UpdateFeedSelection.newest(
                [explicit443],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == explicit443
        )

        // Channel accumulation picks highest eligible release.
        let stable020 = makeFeed(version: "0.2.0", build: "20", sha256: validHashA, channel: .stable)
        let preview021 = makeFeed(version: "0.2.1-preview.1", build: "21", sha256: validHashA, channel: .preview)
        let beta022 = makeFeed(version: "0.2.2-beta.1", build: "22", sha256: validHashA, channel: .beta)

        #expect(
            UpdateFeedSelection.newest(
                [stable020, preview021, beta022],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == stable020
        )
        #expect(
            UpdateFeedSelection.newest(
                [stable020, preview021, beta022],
                newerThan: current,
                channel: .preview,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == preview021
        )
        #expect(
            UpdateFeedSelection.newest(
                [stable020, preview021, beta022],
                newerThan: current,
                channel: .beta,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == beta022
        )

        // Conflicting SHA-256 for the same version fails closed (drops both).
        let shaSourceA = makeFeed(
            version: "0.3.0",
            build: "30",
            downloadURL: URL(string: "https://updates.example.com/Markode-0.3.0-30.dmg")!,
            sha256: validHashA,
            size: 2048
        )
        let shaSourceB = makeFeed(
            version: "v0.3.0",
            build: "30",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.3.0-30.dmg")!,
            sha256: validHashB,
            size: 2048
        )
        #expect(
            UpdateFeedSelection.newest(
                [shaSourceA, shaSourceB],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == nil
        )
        #expect(
            UpdateFeedSelection.newest(
                [shaSourceA, shaSourceB, stable020],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == stable020
        )

        // Conflicting size for the same version (even with matching SHA-256) fails closed (drops both).
        let sizeSourceA = makeFeed(
            version: "0.3.0",
            build: "30",
            downloadURL: URL(string: "https://updates.example.com/Markode-0.3.0-30.dmg")!,
            sha256: validHashA,
            size: 2048
        )
        let sizeSourceB = makeFeed(
            version: "0.3.0",
            build: "30",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.3.0-30.dmg")!,
            sha256: validHashA,
            size: 4096
        )
        #expect(
            UpdateFeedSelection.newest(
                [sizeSourceA, sizeSourceB],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == nil
        )
        #expect(
            UpdateFeedSelection.newest(
                [sizeSourceA, sizeSourceB, stable020],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == stable020
        )

        // Matching mirror with identical SHA-256 and size succeeds and retains mirror URL as fallback.
        let matchingMirror = makeFeed(
            version: "0.3.0",
            build: "30",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.3.0-30.dmg")!,
            sha256: validHashA,
            size: 2048
        )
        var sizeSourceAWithFallback = sizeSourceA
        sizeSourceAWithFallback.fallbackDownloadURLs = [matchingMirror.downloadURL]
        #expect(
            UpdateFeedSelection.newest(
                [sizeSourceA, matchingMirror],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == sizeSourceAWithFallback
        )

        // Higher minimumSystemVersion from any source for the same version rejects that version.
        let os16Feed = makeFeed(
            version: "0.3.0",
            build: "30",
            minimumSystemVersion: "16.0",
            downloadURL: URL(string: "https://updates.example.com/Markode-0.3.0-30.dmg")!,
            sha256: validHashA,
            size: 2048
        )
        let os15Feed = makeFeed(
            version: "0.3.0",
            build: "30",
            minimumSystemVersion: "15.0",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.3.0-30.dmg")!,
            sha256: validHashA,
            size: 2048
        )
        #expect(
            UpdateFeedSelection.newest(
                [os16Feed, os15Feed],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == nil
        )
    }

    @Test
    func updateFeedRequestCachePolicyAndHeaders() {
        let staticURL = URL(string: "https://updates.example.com/markode/updates.json")!
        let githubURL = URL(string: "https://api.github.com/repos/elijah7x/markode/releases?per_page=10")!

        let autoConfig = UpdateFeedRequest.makeSessionConfiguration(isManual: false, timeoutInterval: 10)
        #expect(autoConfig.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(autoConfig.urlCache == nil)
        #expect(!autoConfig.waitsForConnectivity)

        let manualConfig = UpdateFeedRequest.makeSessionConfiguration(isManual: true, timeoutInterval: 15)
        #expect(manualConfig.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(manualConfig.timeoutIntervalForRequest == 15)
        #expect(manualConfig.timeoutIntervalForResource == 15)
        #expect(manualConfig.urlCache == nil)

        let autoStatic = UpdateFeedRequest.makeRequest(
            url: staticURL,
            kind: .staticFeed,
            userAgent: "Markode/0.2.0",
            timeoutInterval: 10,
            isManual: false
        )
        #expect(autoStatic.httpMethod == "GET")
        #expect(autoStatic.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(autoStatic.value(forHTTPHeaderField: "User-Agent") == "Markode/0.2.0")
        #expect(autoStatic.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(autoStatic.value(forHTTPHeaderField: "X-GitHub-Api-Version") == nil)
        #expect(autoStatic.value(forHTTPHeaderField: "Cache-Control") == nil)
        #expect(autoStatic.value(forHTTPHeaderField: "Pragma") == nil)

        let manualGitHub = UpdateFeedRequest.makeRequest(
            url: githubURL,
            kind: .githubReleases,
            userAgent: "Markode/0.2.0",
            timeoutInterval: 10,
            isManual: true
        )
        #expect(manualGitHub.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(manualGitHub.value(forHTTPHeaderField: "User-Agent") == "Markode/0.2.0")
        #expect(manualGitHub.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(manualGitHub.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
        #expect(manualGitHub.value(forHTTPHeaderField: "Cache-Control") == "no-cache")
        #expect(manualGitHub.value(forHTTPHeaderField: "Pragma") == "no-cache")
    }

    @Test
    func gitHubReleasesAssetNameParsingAndChannelFiltering() throws {
        let stableAsset = try #require(GitHubReleasesFeedParser.parseAssetName("Markode-0.2.0-42.dmg"))
        #expect(stableAsset.version == "0.2.0")
        #expect(stableAsset.build == "42")
        #expect(stableAsset.appVersion == AppVersion(version: "0.2.0", build: "42"))
        #expect(stableAsset.appVersion.channel == .stable)

        let previewAsset = try #require(GitHubReleasesFeedParser.parseAssetName("Markode-0.3.0-preview.2-45.dmg"))
        #expect(previewAsset.version == "0.3.0-preview.2")
        #expect(previewAsset.build == "45")
        #expect(previewAsset.appVersion.channel == .preview)

        let betaAsset = try #require(GitHubReleasesFeedParser.parseAssetName("Markode-0.3.0-beta.1-44.dmg"))
        #expect(betaAsset.version == "0.3.0-beta.1")
        #expect(betaAsset.build == "44")
        #expect(betaAsset.appVersion.channel == .beta)

        #expect(GitHubReleasesFeedParser.parseAssetName("TokenTaken-0.2.0-42.dmg") == nil)
        #expect(GitHubReleasesFeedParser.parseAssetName("Markode-0.2.0-42.zip") == nil)
        #expect(GitHubReleasesFeedParser.parseAssetName("Markode-0.2.0.dmg") == nil)
        #expect(GitHubReleasesFeedParser.parseAssetName("Markode-.dmg") == nil)

        let json = """
        [
          {
            "body": "Stable 0.2.0",
            "published_at": "2026-12-03T00:00:00Z",
            "draft": false,
            "prerelease": false,
            "assets": [
              {
                "name": "Markode-0.2.0-40.dmg",
                "browser_download_url": "https://updates.example.com/bad-digest/Markode-0.2.0-40.dmg",
                "size": 10000000,
                "digest": "sha256:not-a-hash"
              },
              {
                "name": "Markode-0.2.0-40.dmg",
                "browser_download_url": "https://updates.example.com/Markode-0.2.0-40.dmg",
                "size": 10000000,
                "digest": "sha256:\(validHashA.uppercased())"
              }
            ]
          },
          {
            "body": "Preview 0.2.1",
            "published_at": "2026-12-04T00:00:00Z",
            "draft": false,
            "prerelease": true,
            "assets": [
              {
                "name": "Markode-0.2.1-preview.1-41.dmg",
                "browser_download_url": "https://updates.example.com/Markode-0.2.1-preview.1-41.dmg",
                "size": 10000000,
                "digest": "sha256:\(validHashA)"
              }
            ]
          },
          {
            "body": "Beta 0.2.2",
            "published_at": "2026-12-05T00:00:00Z",
            "draft": false,
            "prerelease": true,
            "assets": [
              {
                "name": "Markode-0.2.2-beta.1-42.dmg",
                "browser_download_url": "https://updates.example.com/Markode-0.2.2-beta.1-42.dmg",
                "size": 10000000,
                "digest": "sha256:\(validHashA)"
              }
            ]
          },
          {
            "body": "Rejected prerelease with stable version",
            "published_at": "2026-12-05T01:00:00Z",
            "draft": false,
            "prerelease": true,
            "assets": [
              {
                "name": "Markode-0.3.0-50.dmg",
                "browser_download_url": "https://updates.example.com/Markode-0.3.0-50.dmg",
                "size": 10000000,
                "digest": "sha256:\(validHashB)"
              }
            ]
          },
          {
            "body": "Rejected draft release",
            "published_at": "2026-12-05T02:00:00Z",
            "draft": true,
            "prerelease": true,
            "assets": [
              {
                "name": "Markode-0.4.0-beta.1-60.dmg",
                "browser_download_url": "https://updates.example.com/Markode-0.4.0-beta.1-60.dmg",
                "size": 10000000,
                "digest": "sha256:\(validHashB)"
              }
            ]
          }
        ]
        """

        let stableParsed = try GitHubReleasesFeedParser.parse(
            data: Data(json.utf8),
            allowedDownloadHosts: allowedHosts,
            channel: .stable
        )
        #expect(stableParsed.feeds.map(\.version) == ["0.2.0"])
        #expect(stableParsed.feeds.map(\.channel) == [.stable])
        #expect(stableParsed.feeds.first?.minimumSystemVersion == "15.0")
        #expect(stableParsed.feeds.first?.sha256 == validHashA)

        let previewParsed = try GitHubReleasesFeedParser.parse(
            data: Data(json.utf8),
            allowedDownloadHosts: allowedHosts,
            channel: .preview
        )
        #expect(previewParsed.feeds.map(\.version) == ["0.2.0", "0.2.1-preview.1"])
        #expect(previewParsed.feeds.map(\.channel) == [.stable, .preview])

        let betaParsed = try GitHubReleasesFeedParser.parse(
            data: Data(json.utf8),
            allowedDownloadHosts: allowedHosts,
            channel: .beta
        )
        #expect(betaParsed.feeds.map(\.version) == ["0.2.0", "0.2.1-preview.1", "0.2.2-beta.1"])
        #expect(betaParsed.feeds.map(\.channel) == [.stable, .preview, .beta])
    }

    @Test
    func gitHubReleasesParserDropsMismatchedPrereleaseFlagForHashedAndPendingAssets() throws {
        let mismatchedReleases = [
            GitHubRelease(
                body: "Stable version marked prerelease",
                publishedAt: "2026-12-07T00:00:00Z",
                draft: false,
                prerelease: true,
                assets: [
                    GitHubRelease.Asset(
                        name: "Markode-0.3.0-50.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.3.0-50.dmg",
                        size: 10_000_000,
                        digest: "sha256:\(validHashA)"
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.3.1-51.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.3.1-51.dmg",
                        size: 10_000_000,
                        digest: nil
                    ),
                ]
            ),
            GitHubRelease(
                body: "Preview and Beta versions not marked prerelease",
                publishedAt: "2026-12-07T01:00:00Z",
                draft: false,
                prerelease: false,
                assets: [
                    GitHubRelease.Asset(
                        name: "Markode-0.3.2-preview.1-52.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.3.2-preview.1-52.dmg",
                        size: 10_000_000,
                        digest: "sha256:\(validHashA)"
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.3.3-preview.1-53.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.3.3-preview.1-53.dmg",
                        size: 10_000_000,
                        digest: nil
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.3.4-beta.1-54.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.3.4-beta.1-54.dmg",
                        size: 10_000_000,
                        digest: "sha256:\(validHashB)"
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.3.5-beta.1-55.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.3.5-beta.1-55.dmg",
                        size: 10_000_000,
                        digest: nil
                    ),
                ]
            ),
        ]

        for channel in UpdateChannel.allCases {
            let parsed = GitHubReleasesFeedParser.parse(
                releases: mismatchedReleases,
                allowedDownloadHosts: allowedHosts,
                channel: channel
            )
            #expect(parsed.feeds.isEmpty)
            #expect(parsed.pendingDigestVersions.isEmpty)
        }

        // Validly flagged counterparts (hashed and pending) still parse as expected.
        let matchingReleases = [
            GitHubRelease(
                body: "Valid stable",
                publishedAt: "2026-12-07T02:00:00Z",
                draft: false,
                prerelease: false,
                assets: [
                    GitHubRelease.Asset(
                        name: "Markode-0.4.0-60.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.4.0-60.dmg",
                        size: 10_000_000,
                        digest: "sha256:\(validHashA)"
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.4.1-61.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.4.1-61.dmg",
                        size: 10_000_000,
                        digest: nil
                    ),
                ]
            ),
            GitHubRelease(
                body: "Valid preview and beta",
                publishedAt: "2026-12-07T03:00:00Z",
                draft: false,
                prerelease: true,
                assets: [
                    GitHubRelease.Asset(
                        name: "Markode-0.4.2-preview.1-62.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.4.2-preview.1-62.dmg",
                        size: 10_000_000,
                        digest: "sha256:\(validHashA)"
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.4.3-preview.1-63.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.4.3-preview.1-63.dmg",
                        size: 10_000_000,
                        digest: nil
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.4.4-beta.1-64.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.4.4-beta.1-64.dmg",
                        size: 10_000_000,
                        digest: "sha256:\(validHashB)"
                    ),
                    GitHubRelease.Asset(
                        name: "Markode-0.4.5-beta.1-65.dmg",
                        browserDownloadURL: "https://updates.example.com/Markode-0.4.5-beta.1-65.dmg",
                        size: 10_000_000,
                        digest: nil
                    ),
                ]
            ),
        ]

        let combined = GitHubReleasesFeedParser.parse(
            releases: mismatchedReleases + matchingReleases,
            allowedDownloadHosts: allowedHosts,
            channel: .beta
        )
        #expect(combined.feeds.map(\.version) == ["0.4.0", "0.4.2-preview.1", "0.4.4-beta.1"])
        #expect(combined.feeds.map(\.channel) == [.stable, .preview, .beta])
        #expect(
            combined.pendingDigestVersions == [
                try #require(AppVersion(version: "0.4.1", build: "61")),
                try #require(AppVersion(version: "0.4.3-preview.1", build: "63")),
                try #require(AppVersion(version: "0.4.5-beta.1", build: "65")),
            ]
        )
    }

    @Test
    func pendingDigestDetectionChannelIsolationAndResolve() throws {
        let current = try #require(AppVersion(version: "0.1.0", build: "10"))
        let v011 = try #require(AppVersion(version: "0.1.1", build: "11"))
        let v020 = try #require(AppVersion(version: "0.2.0", build: "20"))
        let v020Beta = try #require(AppVersion(version: "0.2.0-beta.1", build: "19"))
        let feed011 = makeFeed(version: "0.1.1", build: "11", sha256: validHashA, channel: .stable)
        let feed020 = makeFeed(version: "0.2.0", build: "20", sha256: validHashB, channel: .stable)

        let pendingBetaJSON = """
        [
          {
            "body": "Pending beta",
            "published_at": "2026-12-07T00:00:00Z",
            "draft": false,
            "prerelease": true,
            "assets": [
              {
                "name": "Markode-0.2.0-beta.1-19.dmg",
                "browser_download_url": "https://updates.example.com/Markode-0.2.0-beta.1-19.dmg",
                "size": 10000000,
                "digest": null
              }
            ]
          }
        ]
        """

        let onStable = try GitHubReleasesFeedParser.parse(
            data: Data(pendingBetaJSON.utf8),
            allowedDownloadHosts: allowedHosts,
            channel: .stable
        )
        #expect(onStable.pendingDigestVersions.isEmpty)
        #expect(!onStable.hasPendingDigestCandidate(newerThan: current, channel: .stable))

        let onPreview = try GitHubReleasesFeedParser.parse(
            data: Data(pendingBetaJSON.utf8),
            allowedDownloadHosts: allowedHosts,
            channel: .preview
        )
        #expect(onPreview.pendingDigestVersions.isEmpty)

        let onBeta = try GitHubReleasesFeedParser.parse(
            data: Data(pendingBetaJSON.utf8),
            allowedDownloadHosts: allowedHosts,
            channel: .beta
        )
        #expect(onBeta.pendingDigestVersions == [v020Beta])
        #expect(onBeta.hasPendingDigestCandidate(newerThan: current, channel: .beta))
        #expect(!onBeta.hasPendingDigestCandidate(newerThan: current, channel: .stable))

        // Pending digest without any valid newer feed returns .pendingDigest, never .upToDate.
        #expect(
            UpdateFeedSelection.resolve(
                [makeFeed(version: "0.1.0", build: "10")],
                pendingDigestVersions: [v020],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .pendingDigest(v020)
        )

        // Valid intermediate release alongside a newer pending digest sets newerPendingDigest = true.
        #expect(
            UpdateFeedSelection.resolve(
                [feed011],
                pendingDigestVersions: [v020],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .available(feed011, newerPendingDigest: true)
        )

        // Valid newest release outweighs older pending digest -> newerPendingDigest = false.
        #expect(
            UpdateFeedSelection.resolve(
                [feed020],
                pendingDigestVersions: [v011],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .available(feed020, newerPendingDigest: false)
        )

        // Ineligible beta pending digest on stable channel returns .upToDate.
        #expect(
            UpdateFeedSelection.resolve(
                [],
                pendingDigestVersions: [v020Beta],
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .upToDate
        )
    }

    @Test
    func evaluateCheckMultiStaticSourcesAndCrossSourceConflicts() throws {
        let current = try #require(AppVersion(version: "0.1.0", build: "10"))
        let sameStable = makeFeed(version: "0.1.0", build: "10", sha256: validHashA, size: 1024, channel: .stable)
        let newerStable = makeFeed(version: "0.2.0", build: "20", sha256: validHashA, size: 2048, channel: .stable)
        let newerStableMirror = makeFeed(
            version: "0.2.0",
            build: "20",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.2.0-20.dmg")!,
            sha256: validHashA,
            size: 2048,
            channel: .stable
        )
        let conflictingSHAMirror = makeFeed(
            version: "0.2.0",
            build: "20",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.2.0-20.dmg")!,
            sha256: validHashB,
            size: 2048,
            channel: .stable
        )
        let conflictingSizeMirror = makeFeed(
            version: "0.2.0",
            build: "20",
            downloadURL: URL(string: "https://cdn.example.net/Markode-0.2.0-20.dmg")!,
            sha256: validHashA,
            size: 4096,
            channel: .stable
        )
        let newerPreview = makeFeed(
            version: "0.2.1-preview.1",
            build: "21",
            sha256: validHashB,
            size: 2048,
            channel: .preview
        )
        let pendingStableVersion = try #require(AppVersion(version: "0.2.0", build: "20"))

        let sameStableParsed = GitHubReleasesParseResult(feeds: [sameStable])
        let newerStableParsed = GitHubReleasesParseResult(feeds: [newerStable])
        let newerStableMirrorParsed = GitHubReleasesParseResult(feeds: [newerStableMirror])
        let conflictingSHAParsed = GitHubReleasesParseResult(feeds: [conflictingSHAMirror])
        let conflictingSizeParsed = GitHubReleasesParseResult(feeds: [conflictingSizeMirror])
        let newerPreviewParsed = GitHubReleasesParseResult(feeds: [newerPreview])
        let pendingStableParsed = GitHubReleasesParseResult(feeds: [], pendingDigestVersions: [pendingStableVersion])

        // 1. Multiple static sources merge; one failed static mirror does not block another valid static mirror.
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.failed("Primary static failed"), .feeds(newerStableMirrorParsed)],
                githubReleases: .failed("GitHub failed"),
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.available(newerStableMirror, newerPendingDigest: false))
        )

        // 2. Two static mirrors agree on version/SHA-256/size -> primary selected and alternate URL retained as fallback.
        var newerStableWithMirrorFallback = newerStable
        newerStableWithMirrorFallback.fallbackDownloadURLs = [newerStableMirror.downloadURL]
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.feeds(newerStableParsed), .feeds(newerStableMirrorParsed)],
                githubReleases: .noData,
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.available(newerStableWithMirrorFallback, newerPendingDigest: false))
        )

        // 2b. Static feed and GitHub Releases describing the same release retain both equivalent URLs in order (deduplicated).
        let evalStaticAndGitHub = UpdateFeedSelection.evaluateCheck(
            staticFeeds: [.feeds(newerStableParsed), .feeds(newerStableParsed)],
            githubReleases: .feeds(newerStableMirrorParsed),
            newerThan: current,
            channel: .stable,
            systemVersion: system15,
            allowedDownloadHosts: allowedHosts
        )
        #expect(evalStaticAndGitHub == .checked(.available(newerStableWithMirrorFallback, newerPendingDigest: false)))
        if case .checked(.available(let selected, _)) = evalStaticAndGitHub {
            #expect(selected.downloadURLs == [newerStable.downloadURL, newerStableMirror.downloadURL])
        }

        // 3. Cross-static-source SHA-256 conflict fails closed (rejects both).
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.feeds(newerStableParsed), .feeds(conflictingSHAParsed)],
                githubReleases: .noData,
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.upToDate)
        )

        // 4. Cross-source (static vs GitHub) size conflict fails closed (rejects both).
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.feeds(newerStableParsed)],
                githubReleases: .feeds(conflictingSizeParsed),
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.upToDate)
        )

        // 5. All static sources returning .noData while GitHub succeeds does not fail.
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.noData, .noData],
                githubReleases: .feeds(newerPreviewParsed),
                newerThan: current,
                channel: .preview,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.available(newerPreview, newerPendingDigest: false))
        )
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.noData, .noData],
                githubReleases: .feeds(newerPreviewParsed),
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.upToDate)
        )

        // 6. On preview/beta, GitHub failure with only current Stable static feed returns .failed (never false .upToDate).
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.feeds(sameStableParsed), .noData],
                githubReleases: .failed("GitHub failed"),
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.upToDate)
        )
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.feeds(sameStableParsed), .noData],
                githubReleases: .failed("GitHub failed"),
                newerThan: current,
                channel: .preview,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .failed("GitHub failed")
        )
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.feeds(sameStableParsed), .noData],
                githubReleases: .failed("GitHub failed"),
                newerThan: current,
                channel: .beta,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .failed("GitHub failed")
        )

        // 7. On preview/beta, GitHub failure with a strictly newer Stable static feed delivers that Stable update.
        for channel in UpdateChannel.allCases {
            #expect(
                UpdateFeedSelection.evaluateCheck(
                    staticFeeds: [.noData, .feeds(newerStableParsed)],
                    githubReleases: .failed("GitHub failed"),
                    newerThan: current,
                    channel: channel,
                    systemVersion: system15,
                    allowedDownloadHosts: allowedHosts
                ) == .checked(.available(newerStable, newerPendingDigest: false))
            )
        }

        // 8. Static sources all failed, GitHub has pending digest -> .checked(.pendingDigest).
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeeds: [.failed("Static A failed"), .failed("Static B failed")],
                githubReleases: .feeds(pendingStableParsed),
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.pendingDigest(pendingStableVersion))
        )

        // 9. Single-source overload delegates identically and ignores non-stable static entries.
        let misconfiguredStaticBeta = GitHubReleasesParseResult(
            feeds: [makeFeed(version: "0.3.0-beta.1", build: "30", sha256: validHashB, channel: .beta)]
        )
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeed: .feeds(misconfiguredStaticBeta),
                githubReleases: .noData,
                newerThan: current,
                channel: .beta,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .checked(.upToDate)
        )
        #expect(
            UpdateFeedSelection.evaluateCheck(
                staticFeed: .feeds(misconfiguredStaticBeta),
                githubReleases: .failed("GitHub failed"),
                newerThan: current,
                channel: .stable,
                systemVersion: system15,
                allowedDownloadHosts: allowedHosts
            ) == .failed("GitHub failed")
        )
    }

    private func makeFeed(
        schemaVersion: Int = 1,
        version: String = "0.2.0",
        build: String = "10",
        minimumSystemVersion: String = "15.0",
        downloadURL: URL = URL(string: "https://updates.example.com/Markode-0.2.0-10.dmg")!,
        sha256: String? = nil,
        size: Int64 = 1024,
        notes: String = "Release notes",
        channel: UpdateChannel? = nil
    ) -> UpdateFeed {
        UpdateFeed(
            schemaVersion: schemaVersion,
            version: version,
            build: build,
            minimumSystemVersion: minimumSystemVersion,
            downloadURL: downloadURL,
            sha256: sha256 ?? validHashA,
            size: size,
            notes: notes,
            publishedAt: "2026-12-07T00:00:00Z",
            channel: channel
        )
    }
}
