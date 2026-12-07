import AppKit
import AppUpdateKit
import MarkodeCore
import SwiftUI

struct UpdatesSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let checker = MarkodeUpdates.checker
    private let updater = MarkodeUpdates.updater

    @State private var isWhatsNewExpanded = false

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let notice = updater.justUpdated {
                justUpdatedBannerSection(notice: notice)
            }

            versionAndWhatsNewSection
            softwareUpdateSection
        }
    }

    // MARK: - Section 1: Post-Update Banner

    private func justUpdatedBannerSection(notice: UpdateNotice) -> some View {
        let summaryBullets = bannerSummaryBullets(for: notice)

        return MarkodeSection {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                        .fill(Theme.accentSoft)
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Updated to v\(notice.version)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary)
                        .monospacedDigit()

                    if !summaryBullets.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(summaryBullets.enumerated()), id: \.offset) { _, bullet in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle()
                                        .fill(Theme.inkTertiary)
                                        .frame(width: 3.5, height: 3.5)
                                        .padding(.top, 5.5)
                                        .accessibilityHidden(true)

                                    Text(verbatim: bullet)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.inkSecondary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 12)

                Button("Dismiss") {
                    if reduceMotion {
                        updater.dismissJustUpdated()
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            updater.dismissJustUpdated()
                        }
                    }
                }
                .markodePill(.compact, role: .neutral)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Section 2: Version & What's New

    private var versionAndWhatsNewSection: some View {
        let digest = installedNotesDigest
        let hasWhatsNew = !digest.isEmpty

        return MarkodeSection {
            HStack(spacing: 12) {
                if let appIcon = NSApplication.shared.applicationIconImage {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: "Markode")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.inkPrimary)

                        if let channel = runningPrereleaseChannel {
                            channelBadge(channel)
                        }
                    }

                    Text(verbatim: versionDisplayString)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                }

                Spacer(minLength: 12)

                Button("GitHub Releases") {
                    NSWorkspace.shared.open(MarkodeUpdates.releasesURL)
                }
                .markodePill(.regular, role: .neutral)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) {
                if hasWhatsNew {
                    hairlineDivider
                }
            }

            if hasWhatsNew {
                whatsNewDisclosureRow(digest: digest)
            }
        }
    }

    private func channelBadge(_ channel: UpdateChannel) -> some View {
        let foreground: Color
        let background: Color
        switch channel {
        case .preview:
            foreground = Theme.accent
            background = Theme.accentSoft
        case .beta:
            foreground = Theme.statusWarning
            background = Theme.statusWarning.opacity(0.14)
        case .stable:
            foreground = Theme.inkSecondary
            background = Theme.controlFill
        }

        return Text(verbatim: channel.displayName)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(background, in: Capsule())
    }

    private func whatsNewDisclosureRow(digest: ReleaseNotesDigest) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if reduceMotion {
                    isWhatsNewExpanded.toggle()
                } else {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isWhatsNewExpanded.toggle()
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Text("What's New")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary)

                    Spacer(minLength: 12)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.inkTertiary)
                        .rotationEffect(.degrees(isWhatsNewExpanded ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isWhatsNewExpanded)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isWhatsNewExpanded {
                ReleaseNotesDigestView(digest: digest)
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
            }
        }
    }

    // MARK: - Section 3: Software Update

    private var softwareUpdateSection: some View {
        @Bindable var preferences = model.preferences

        return MarkodeSection(verbatimFooter: UpdateChannel.comparisonFootnote) {
            statusAndActionArea
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) {
                    hairlineDivider
                }

            MarkodeRow("Update channel", showDivider: false) {
                MarkodeMenuPicker(
                    selection: $preferences.updateChannel,
                    options: Array(UpdateChannel.allCases),
                    label: \.displayName
                )
                .disabled(isUpdaterBusy)
            }

            VStack(spacing: 0) {
                Text(verbatim: preferences.updateChannel.detail(runningVersion: checker.currentVersion))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                hairlineDivider
            }

            MarkodeRow("Automatically update", showDivider: false) {
                Toggle("", isOn: $preferences.autoUpdateEnabled)
                    .labelsHidden()
                    .toggleStyle(MarkodeSwitchStyle())
            }
        }
    }

    @ViewBuilder
    private var statusAndActionArea: some View {
        switch updater.phase {
        case .installing:
            progressStatusRow(updater.phase.localizedStatusText ?? String(localized: "Installing update…"))
        case .verifying:
            progressStatusRow(updater.phase.localizedStatusText ?? String(localized: "Verifying update…"))
        case .downloading(let fraction):
            downloadingStatusView(fraction: fraction)
        case .ready(let update):
            readyStatusView(update: update)
        case .idle:
            checkerStatusView(updaterError: nil)
        case .failed(let error):
            checkerStatusView(updaterError: error.localizedMessage)
        }
    }

    private func progressStatusRow(_ title: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.accent)

            Text(verbatim: title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.inkPrimary)

            Spacer(minLength: 0)
        }
        .frame(minHeight: 28)
    }

    private func downloadingStatusView(fraction: Double) -> some View {
        let clamped = min(max(fraction, 0), 1)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: updater.phase.localizedStatusText ?? String(localized: "Downloading update…"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary)

                Spacer(minLength: 8)

                Text(verbatim: clamped.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.inkSecondary)
            }

            ProgressView(value: clamped)
                .progressViewStyle(.linear)
                .tint(Theme.accent)
        }
    }

    private func readyStatusView(update: AvailableUpdate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        verbatim: updater.phase.localizedStatusText
                            ?? String(localized: "Version \(update.version.releaseVersionString) is ready to install")
                    )
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary)
                        .monospacedDigit()

                    if update.feed.size > 0 {
                        Text(verbatim: Self.formattedByteCount(update.feed.size))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(Theme.inkSecondary)
                    }
                }

                Spacer(minLength: 12)

                Button("Restart to Update") {
                    model.installUpdateNow()
                }
                .markodePill(.regular, role: .prominent)
            }

            releaseNotesPreview(for: update.feed.notes)
        }
    }

    @ViewBuilder
    private func checkerStatusView(updaterError: String?) -> some View {
        switch checker.state {
        case .unsupported:
            Text(verbatim: checker.state.localizedStatusText)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.inkTertiary)
                .frame(minHeight: 28, alignment: .leading)

        case .checking:
            progressStatusRow(checker.state.localizedStatusText)

        case .available(let update):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: checker.state.localizedStatusText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                            .monospacedDigit()

                        if update.feed.size > 0 {
                            Text(verbatim: Self.formattedByteCount(update.feed.size))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 8) {
                        Button("Check Again") {
                            Task {
                                await checker.checkNow()
                            }
                        }
                        .markodePill(.regular, role: .neutral)

                        if updaterError != nil {
                            Button("Retry Download") {
                                model.prepareAvailableUpdate()
                            }
                            .markodePill(.regular, role: .prominent)
                        } else {
                            Button("Download Update") {
                                model.prepareAvailableUpdate()
                            }
                            .markodePill(.regular, role: .prominent)
                        }
                    }
                }

                if let updaterError {
                    warningMessageBlock(updaterError, includeOpenReleases: true)
                }

                releaseNotesPreview(for: update.feed.notes)
            }

        case .upToDate:
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(Theme.statusReady)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)

                            Text(verbatim: checker.state.localizedStatusText)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.inkPrimary)
                        }

                        lastCheckedCaption
                    }

                    Spacer(minLength: 12)

                    Button("Check for Updates") {
                        Task {
                            await checker.checkNow()
                        }
                    }
                    .markodePill(.regular, role: .neutral)
                }

                if let updaterError {
                    warningMessageBlock(updaterError, includeOpenReleases: true)
                }
            }

        case .pendingDigest, .failed:
            VStack(alignment: .leading, spacing: 10) {
                warningMessageBlock(checker.state.localizedStatusText, includeOpenReleases: false)

                HStack(spacing: 8) {
                    Button("Try Again") {
                        Task {
                            await checker.checkNow()
                        }
                    }
                    .markodePill(.regular, role: .neutral)

                    Button("Open Releases") {
                        NSWorkspace.shared.open(MarkodeUpdates.releasesURL)
                    }
                    .markodePill(.regular, role: .neutral)

                    Spacer(minLength: 0)
                }
            }

        case .idle:
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: checker.state.localizedStatusText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)

                        lastCheckedCaption
                    }

                    Spacer(minLength: 12)

                    Button("Check for Updates") {
                        Task {
                            await checker.checkNow()
                        }
                    }
                    .markodePill(.regular, role: .neutral)
                }

                if let updaterError {
                    warningMessageBlock(updaterError, includeOpenReleases: true)
                }
            }
        }
    }

    private func warningMessageBlock(_ message: String, includeOpenReleases: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .padding(.top, 2)
                    .accessibilityHidden(true)

                Text(verbatim: message)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.statusWarning)

            if includeOpenReleases {
                Button("Open Releases") {
                    NSWorkspace.shared.open(MarkodeUpdates.releasesURL)
                }
                .markodePill(.compact, role: .neutral)
            }
        }
    }

    @ViewBuilder
    private var lastCheckedCaption: some View {
        if let lastCheckedAt = checker.lastCheckedAt {
            TimelineView(.everyMinute) { context in
                Group {
                    if context.date.timeIntervalSince(lastCheckedAt) < 60 {
                        Text("Last checked just now")
                    } else {
                        Text("Last checked \(relativeTimestamp(for: lastCheckedAt, relativeTo: context.date))")
                    }
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
            }
        }
    }

    @ViewBuilder
    private func releaseNotesPreview(for rawNotes: String) -> some View {
        let selected = ReleaseNotesDigest.selectedNotes(rawNotes, languageCode: preferredLanguageCode)
        let digest = ReleaseNotesDigest.parse(selected)
        let trimmedFallback = selected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !digest.isEmpty {
            ReleaseNotesDigestView(digest: digest)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                        .fill(Theme.controlFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
        } else if !trimmedFallback.isEmpty {
            Text(verbatim: trimmedFallback)
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkSecondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                        .fill(Theme.controlFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusWell, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    // MARK: - Helpers

    private var preferredLanguageCode: String {
        if let first = Locale.preferredLanguages.first,
           first.lowercased().hasPrefix("zh") {
            return "zh-Hans"
        }
        return "en"
    }

    private var installedVersionText: String {
        if let version = checker.currentVersion {
            return version.releaseVersionString
        }
        return MarkodeUpdates.bundleReleaseVersionString(.main)
    }

    private var versionDisplayString: String {
        if let version = checker.currentVersion {
            return "v\(version.releaseVersionString) (\(version.build))"
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "v\(installedVersionText) (\(build))"
    }

    private var runningPrereleaseChannel: UpdateChannel? {
        guard let channel = checker.currentVersion?.channel, channel != .stable else {
            return nil
        }
        return channel
    }

    private var isUpdaterBusy: Bool {
        switch updater.phase {
        case .downloading, .verifying, .installing:
            true
        case .idle, .ready, .failed:
            false
        }
    }

    private var storedInstalledNotes: String? {
        if let stored = updater.installedReleaseNotes,
           ReleaseNotesDigest.matchesInstalledVersion(
               stored.version,
               installed: checker.currentVersion,
               fallbackVersionText: installedVersionText
           ),
           !stored.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stored.notes
        }
        if let notice = updater.justUpdated,
           ReleaseNotesDigest.matchesInstalledVersion(
               notice.version,
               installed: checker.currentVersion,
               fallbackVersionText: installedVersionText
           ),
           !notice.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return notice.notes
        }
        return nil
    }

    private var installedNotesDigest: ReleaseNotesDigest {
        let resolved = ReleaseNotesDigest.resolvedNotes(
            remoteNotes: storedInstalledNotes,
            bundledChangelog: MarkodeUpdates.bundledChangelogText(),
            versionText: installedVersionText,
            languageCode: preferredLanguageCode
        )
        return ReleaseNotesDigest.parse(resolved)
    }

    private func bannerSummaryBullets(for notice: UpdateNotice) -> [String] {
        let resolved = ReleaseNotesDigest.resolvedNotes(
            remoteNotes: notice.notes,
            bundledChangelog: MarkodeUpdates.bundledChangelogText(),
            versionText: notice.version,
            languageCode: preferredLanguageCode
        )
        let digest = ReleaseNotesDigest.parse(resolved)
        if !digest.isEmpty {
            return Array(digest.sections.flatMap(\.bullets).prefix(2))
        }
        if let firstLine = resolved?
            .split(separator: "\n")
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            return [firstLine]
        }
        return []
    }

    private func relativeTimestamp(for date: Date, relativeTo now: Date) -> String {
        Self.relativeDateFormatter.locale = locale
        return Self.relativeDateFormatter.localizedString(for: min(date, now), relativeTo: now)
    }

    private static func formattedByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct ReleaseNotesDigestView: View {
    let digest: ReleaseNotesDigest

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(digest.sections) { section in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(dotColor(for: section.category))
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)

                        Text(categoryTitle(for: section.category))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.inkPrimary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(section.bullets.enumerated()), id: \.offset) { _, bullet in
                            HStack(alignment: .top, spacing: 7) {
                                Circle()
                                    .fill(Theme.inkTertiary)
                                    .frame(width: 3.5, height: 3.5)
                                    .padding(.top, 6)
                                    .accessibilityHidden(true)

                                Text(verbatim: bullet)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.inkSecondary)
                                    .lineSpacing(2.5)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.leading, 2)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dotColor(for category: ReleaseNoteCategory) -> Color {
        switch category {
        case .newFeatures:
            Theme.accent
        case .refinements:
            Theme.inkSecondary
        case .bugFixes:
            Theme.statusReady
        }
    }

    private func categoryTitle(for category: ReleaseNoteCategory) -> LocalizedStringKey {
        switch category {
        case .newFeatures:
            "New features"
        case .refinements:
            "Refinements"
        case .bugFixes:
            "Bug fixes"
        }
    }
}
