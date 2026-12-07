import AppUpdateKit
import Foundation
import MarkodeCore
import Synchronization

enum MarkodeUpdates {
    nonisolated static let bundleIdentifier = "dev.tivano.Markode"
    nonisolated static let teamIdentifier = "5WF7HRPLRX"
    nonisolated static let assetPrefix = "Markode"
    nonisolated static let appBundleName = "Markode.app"
    nonisolated static let releaseVersionInfoKey = "MarkodeReleaseVersion"
    nonisolated static let releasesURL = URL(string: "https://github.com/elijah7x/markode/releases")!

    nonisolated static let staticFeedURLs: [URL] = [
        URL(string: "https://elijah.ac.cn/markode/updates.json")!,
        URL(string: "https://elijah7x.github.io/markode/updates.json")!,
        URL(string: "https://raw.githubusercontent.com/elijah7x/markode/gh-pages/updates.json")!,
    ]

    nonisolated static let githubReleasesURL = URL(
        string: "https://api.github.com/repos/elijah7x/markode/releases?per_page=50"
    )!

    nonisolated static let allowedDownloadHosts: Set<String> = [
        "elijah.ac.cn",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    nonisolated static let defaultsKeys = UpdateDefaultsKeys.prefixed("markode")

    nonisolated static var updatesRootDirectory: URL {
        FragmentStore.defaultRoot().appendingPathComponent("Updates", isDirectory: true)
    }

    private static var automaticCheckEnabledHook: @MainActor @Sendable () -> Bool = {
        UserDefaults.standard.object(forKey: "markode.autoUpdateEnabled") == nil
            ? true
            : UserDefaults.standard.bool(forKey: "markode.autoUpdateEnabled")
    }

    private static var automaticInstallEnabledHook: @MainActor @Sendable () -> Bool = {
        false
    }

    nonisolated private static let bundledChangelogCache = Mutex<String??>(nil)

    nonisolated static let configuration = UpdateConfiguration(
        bundleIdentifier: bundleIdentifier,
        teamIdentifier: teamIdentifier,
        assetPrefix: assetPrefix,
        appBundleName: appBundleName,
        releaseVersionInfoKey: releaseVersionInfoKey,
        userAgentName: "Markode",
        staticFeedURLs: staticFeedURLs,
        githubReleasesURL: githubReleasesURL,
        releasesPageURL: releasesURL,
        allowedDownloadHosts: allowedDownloadHosts,
        defaultMinimumSystemVersion: "15.0",
        defaultsKeys: defaultsKeys,
        automaticCheckEnabled: {
            MarkodeUpdates.automaticCheckEnabledHook()
        },
        automaticInstallEnabled: {
            MarkodeUpdates.automaticInstallEnabledHook()
        }
    )

    static let updater = AppUpdater(
        configuration: configuration,
        updatesRootDirectory: updatesRootDirectory,
        bundledChangelogProvider: { bundledChangelogText() }
    )

    static let checker = UpdateChecker(
        configuration: configuration,
        onUpdateAvailable: { update in
            MarkodeUpdates.updater.prepare(update)
        },
        onChannelChanged: { channel in
            MarkodeUpdates.updater.updateChannelChanged(to: channel)
        }
    )

    static func configure(
        automaticCheckEnabled: @escaping @MainActor @Sendable () -> Bool,
        automaticInstallEnabled: @escaping @MainActor @Sendable () -> Bool,
        canInstallSilently: @escaping @MainActor () -> Bool
    ) {
        automaticCheckEnabledHook = automaticCheckEnabled
        automaticInstallEnabledHook = automaticInstallEnabled
        updater.canInstallSilently = canInstallSilently
    }

    nonisolated static func bundleAppVersion(_ bundle: Bundle = .main) -> AppVersion? {
        UpdateChecker.bundleAppVersion(bundle, releaseVersionInfoKey: releaseVersionInfoKey)
    }

    nonisolated static func bundleReleaseVersionString(_ bundle: Bundle = .main) -> String {
        UpdateChecker.bundleReleaseVersionString(bundle, releaseVersionInfoKey: releaseVersionInfoKey)
    }

    nonisolated static func bundledChangelogText() -> String? {
        bundledChangelogCache.withLock { cached in
            if let cached {
                return cached
            }
            let loaded: String?
            if let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md") {
                loaded = try? String(contentsOf: url, encoding: .utf8)
            } else {
                loaded = nil
            }
            cached = .some(loaded)
            return loaded
        }
    }
}

extension UpdateCheckState {
    nonisolated var localizedStatusText: String {
        switch self {
        case .idle:
            String(localized: "Check for newer versions of Markode.")
        case .checking:
            String(localized: "Checking for updates…")
        case .upToDate:
            String(localized: "Markode is up to date")
        case .available(let update):
            String(localized: "Version \(update.version.releaseVersionString) is available")
        case .pendingDigest:
            String(localized: "A new release is still being finalized. Try again in a moment.")
        case .failed(let error):
            error.localizedMessage
        case .unsupported:
            String(localized: "Updates require a signed Release build.")
        }
    }
}

extension AppUpdater.Phase {
    nonisolated var localizedStatusText: String? {
        switch self {
        case .idle:
            nil
        case .downloading:
            String(localized: "Downloading update…")
        case .verifying:
            String(localized: "Verifying update…")
        case .ready(let update):
            String(localized: "Version \(update.version.releaseVersionString) is ready to install")
        case .installing:
            String(localized: "Installing update…")
        case .failed(let error):
            error.localizedMessage
        }
    }

    nonisolated var localizedErrorMessage: String? {
        if case .failed(let error) = self {
            return error.localizedMessage
        }
        return nil
    }
}

extension UpdateError {
    nonisolated var localizedMessage: String {
        switch self {
        case .unsupportedEnvironment:
            return String(localized: "Updates are only supported in Developer ID signed builds.")
        case .missingBundleVersion:
            return String(localized: "Could not determine the installed version of Markode.")
        case .invalidResponse:
            return String(localized: "Could not check for updates.")
        case .httpStatus(let code):
            return String(localized: "Update check failed (HTTP \(code)).")
        case .decodingFailed:
            return String(localized: "Could not read update information.")
        case .networkFailure(let detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? String(localized: "Could not check for updates.") : trimmed
        case .pendingDigest:
            return String(localized: "A new release is still being finalized. Try again in a moment.")
        case .allSourcesFailed(let errors):
            return errors.first?.localizedMessage ?? String(localized: "Could not check for updates.")
        case .cancelled:
            return String(localized: "Update cancelled.")

        case .disallowedDownloadURL:
            return String(localized: "The update download URL is not trusted.")
        case .disallowedRedirect:
            return String(localized: "The update download redirected to an untrusted host.")
        case .downloadFailed(statusCode: let statusCode):
            if let statusCode {
                return String(localized: "Update download failed (HTTP \(statusCode)).")
            }
            return String(localized: "Update download failed.")
        case .allDownloadMirrorsFailed(let errors):
            return errors.last?.localizedMessage ?? String(localized: "Update download failed.")

        case .fileSizeMismatch:
            return String(localized: "The downloaded update size did not match.")
        case .checksumMismatch:
            return String(localized: "The downloaded update failed its checksum check.")
        case .diskImageAttachFailed:
            return String(localized: "The downloaded disk image could not be opened.")
        case .missingAppBundleInDiskImage:
            return String(localized: "The disk image does not contain Markode.app.")
        case .extractionFailed:
            return String(localized: "The update could not be copied.")
        case .verificationTimedOut:
            return String(localized: "An update verification step timed out.")

        case .unsignedBundle:
            return String(localized: "The downloaded app is not signed.")
        case .invalidSigningRequirement:
            return String(localized: "Could not build the update code-signing requirement.")
        case .invalidCodeSignature:
            return String(localized: "The downloaded app signature is not valid for Markode.")
        case .gatekeeperRejected:
            return String(localized: "Gatekeeper did not accept the downloaded update.")
        case .bundleIdentifierMismatch:
            return String(localized: "The downloaded app bundle identifier did not match Markode.")
        case .bundleVersionMismatch:
            return String(localized: "The downloaded app version did not match the update feed.")

        case .destinationNotWritable(let path):
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if url.path == "/Applications" || url.deletingLastPathComponent().path == "/Applications" {
                return String(
                    localized: "Markode lacks permission to write to /Applications. Update manually from the download page."
                )
            }
            return String(
                localized: "Markode cannot update itself in this folder. Move it to Applications or update manually."
            )
        case .stagingFailed:
            return String(localized: "Could not prepare the update for installation.")
        case .backupFailed:
            return String(localized: "Could not back up the current Markode app before updating.")
        case .swapFailed:
            return String(localized: "Could not replace the current Markode app with the update.")
        case .rollbackFailed:
            return String(
                localized: "Could not restore the previous Markode app after a failed update. Update manually from the download page."
            )
        case .relaunchTimedOut:
            return String(localized: "The update could not restart Markode.")
        case .installHelperFailed:
            return String(localized: "Could not start the update installer.")
        case .ioFailure(let detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? String(localized: "Update failed due to a file system error.") : trimmed
        }
    }
}
