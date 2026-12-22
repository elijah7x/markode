import AppKit
import AppUpdateKit
import MarkodeCore
import SwiftUI

private nonisolated struct NotesSource: Equatable, Sendable {
    let raw: String?
    let language: String
    var installedVersion: String?

    @concurrent
    func parse() async -> ParsedNotes {
        let text: String?
        if let installedVersion {
            text = ReleaseNotesDigest.resolvedNotes(
                remoteNotes: raw,
                bundledChangelog: MarkodeUpdates.bundledChangelogText(),
                versionText: installedVersion,
                languageCode: language
            )
        } else {
            text = ReleaseNotesDigest.selectedNotes(raw, languageCode: language)
        }
        return ParsedNotes(source: self, text: text ?? "", digest: ReleaseNotesDigest.parse(text))
    }
}

private nonisolated struct ParsedNotes: Sendable {
    let source: NotesSource
    let text: String
    let digest: ReleaseNotesDigest
}

/// Native Colophon About settings page: live update header, unified full-width release notes
/// stream, merged update preferences tray, and credits & licenses tray.
struct UpdatesSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isWindowVisible = false
    @State private var installed: ParsedNotes?
    @State private var incoming: ParsedNotes?

    private let checker = MarkodeUpdates.checker
    private let updater = MarkodeUpdates.updater

    @State private var isTotemHovering = false
    @State private var isReleaseNotesExpanded = false
    @State private var showingInstalledNotes = false
    @State private var isPreferencesExpanded = false
    @State private var isCreditsExpanded = false

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    private static let iso8601WithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let iso8601Standard: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private var toggleAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.20)
    }

    var body: some View {
        let availableUpdate = activeAvailableUpdate
        let availableSource = NotesSource(raw: availableUpdate?.feed.notes, language: preferredLanguageCode)
        let installedSource = NotesSource(
            raw: storedInstalledNotes, language: preferredLanguageCode, installedVersion: installedVersionText
        )
        let current = installed?.source == installedSource ? installed : nil
        let available = incoming?.source == availableSource ? incoming : nil
        let hasCurrentNotes = current?.text.isEmpty == false
        let hasAvailableNotes = available?.text.isEmpty == false
        let isDisplayingInstalledNotes = hasCurrentNotes && (!hasAvailableNotes || showingInstalledNotes)

        VStack(alignment: .leading, spacing: 0) {
            colophonHeaderSection

            VStack(alignment: .leading, spacing: 10) {
                if hasAvailableNotes || hasCurrentNotes {
                    releaseNotesTray(
                        availableUpdate: availableUpdate,
                        currentNotes: current?.text ?? "",
                        hasCurrentNotes: hasCurrentNotes,
                        currentDigest: current?.digest ?? ReleaseNotesDigest(sections: []),
                        availableNotes: available?.text ?? "",
                        hasAvailableNotes: hasAvailableNotes,
                        availableDigest: available?.digest ?? ReleaseNotesDigest(sections: [])
                    )
                }

                updatePreferencesTray
                creditsTray
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UpdateWindowVisibility(isVisible: $isWindowVisible))
        .task(id: installedSource) {
            guard installed?.source != installedSource else { return }
            let result = await installedSource.parse()
            if !Task.isCancelled { installed = result }
        }
        .task(id: availableSource) {
            guard incoming?.source != availableSource else { return }
            let result = await availableSource.parse()
            if !Task.isCancelled { incoming = result }
        }
        .onAppear {
            if activeAvailableUpdate != nil || matchingJustUpdatedNotice != nil {
                isReleaseNotesExpanded = true
            }
        }
        .onChange(of: activeAvailableUpdate?.version) { _, version in
            if version != nil {
                withAnimation(toggleAnimation) {
                    isReleaseNotesExpanded = true
                }
            } else {
                showingInstalledNotes = false
            }
        }
        .onChange(of: matchingJustUpdatedNotice?.version) { _, version in
            if version != nil && activeAvailableUpdate == nil {
                withAnimation(toggleAnimation) {
                    isReleaseNotesExpanded = true
                }
            }
        }
        .onDisappear {
            if isReleaseNotesExpanded && isDisplayingInstalledNotes && matchingJustUpdatedNotice != nil {
                updater.dismissJustUpdated()
            }
        }
    }

    // MARK: - Layer 1: Colophon Identity & Unified Live Update Header

    private var colophonHeaderSection: some View {
        HStack(alignment: .center, spacing: 16) {
            ColophonTotem(
                monochromeAsset: "FamilyTotemMarkode",
                colorAsset: "FamilyTotemMarkodeColor",
                size: 58,
                isHovering: isTotemHovering
            )
            .onHover { hovering in
                guard isTotemHovering != hovering else { return }
                isTotemHovering = hovering
            }

            VStack(alignment: .leading, spacing: 5) {
                identityTitleRow
                liveStatusLine
            }

            Spacer(minLength: 12)

            actionSlot
        }
        .padding(.bottom, 22)
    }

    private var identityTitleRow: some View {
        let channel = model.preferences.updateChannel
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "Markode")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary)
            Text(verbatim: installedVersionText)
                .font(.system(size: 14, weight: .regular).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
            Text(verbatim: "(\(installedBuildText))")
                .font(.system(size: 13, weight: .regular).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary.opacity(0.70))
            if channel != .stable {
                Text(verbatim: "·")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Theme.inkSecondary.opacity(0.45))
                    .accessibilityHidden(true)
                Text(verbatim: channel.displayName)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Theme.inkSecondary.opacity(0.65))
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var liveStatusLine: some View {
        Group {
            if case .downloading(let fraction) = updater.phase {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: updater.phase.localizedStatusText ?? String(localized: "Downloading update…"))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    AboutSlimProgressBar(fraction: fraction)
                        .frame(maxWidth: 180)
                }
            } else if updater.phase == .verifying || updater.phase == .installing {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: updater.phase.localizedStatusText ?? String(localized: "Installing update…"))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    AboutIndeterminateSlimProgressBar(isWindowVisible: isWindowVisible)
                        .frame(maxWidth: 180)
                }
            } else if let ready = readyUpdate, newerAvailableUpdate == nil {
                statusDotLine(
                    color: ColophonTheme.statusSuccess,
                    text: String(localized: "Version \(ready.version.releaseVersionString) is ready to install")
                )
            } else if checker.state == .checking {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 12, height: 12)
                    Text("Checking for updates…")
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
            } else if case .failed(let error) = updater.phase {
                statusDotLine(color: Theme.statusWarning, text: error.localizedMessage, lineLimit: 2)
            } else if case .failed(let error) = checker.state {
                statusDotLine(color: Theme.statusWarning, text: error.localizedMessage, lineLimit: 2)
            } else if case .pendingDigest = checker.state {
                statusDotLine(color: Theme.statusWarning, text: checker.state.localizedStatusText, lineLimit: 2)
            } else if let update = activeAvailableUpdate {
                statusDotLine(
                    color: Theme.accent,
                    text: availableUpdateStatusText(for: update)
                )
            } else if checker.state == .unsupported {
                Text(verbatim: checker.state.localizedStatusText)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            } else if let notice = matchingJustUpdatedNotice {
                statusDotLine(
                    color: ColophonTheme.statusSuccess,
                    text: String(localized: "Updated to \(cleanedVersionString(notice.version))")
                )
            } else if let lastCheckedAt = checker.lastCheckedAt {
                if isWindowVisible {
                    TimelineView(.everyMinute) { context in
                        lastCheckLabel(lastCheckedAt, relativeTo: context.date)
                    }
                } else {
                    lastCheckLabel(lastCheckedAt, relativeTo: .now)
                }
            } else if checker.state == .upToDate {
                Text("Up to date")
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            } else {
                Text("Not checked yet")
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 12.5, weight: .regular).monospacedDigit())
    }

    private func statusDotLine(color: Color, text: String, lineLimit: Int = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
                .offset(y: -1)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: lineLimit > 1)
        }
    }

    private func availableUpdateStatusText(for update: AvailableUpdate) -> String {
        var parts = [String(localized: "Version \(update.version.releaseVersionString) available")]
        if let publishedDate = Self.parseISO8601Date(update.feed.publishedAt) {
            parts.append(publishedDate.formatted(date: .abbreviated, time: .omitted))
        }
        if update.feed.size > 0 {
            parts.append(Self.formattedByteCount(update.feed.size))
        }
        return parts.joined(separator: " · ")
    }

    private func lastCheckLabel(_ date: Date, relativeTo now: Date) -> some View {
        let checked = checkedRelativeText(for: date, relativeTo: now)
        let prefix = checker.state == .upToDate ? String(localized: "Up to date") + " · " : ""
        return Text(verbatim: prefix + checked)
            .foregroundStyle(Theme.inkSecondary)
            .lineLimit(1)
    }

    private func checkedRelativeText(for lastCheckedAt: Date, relativeTo now: Date) -> String {
        if now.timeIntervalSince(lastCheckedAt) < 60 {
            return String(localized: "Checked just now")
        }
        Self.relativeDateFormatter.locale = locale
        let relative = Self.relativeDateFormatter.localizedString(for: min(lastCheckedAt, now), relativeTo: now)
        return String(localized: "Checked \(relative)")
    }

    @ViewBuilder
    private var actionSlot: some View {
        if let ready = readyUpdate, let newer = newerAvailableUpdate {
            HStack(spacing: 8) {
                VersionActionCapsuleButton("Restart now", isProminent: true) {
                    model.installUpdateNow()
                }
                .help(Text(verbatim: String(localized: "Installs Markode \(ready.version.releaseVersionString) and relaunches")))

                VersionActionCapsuleButton("Download update", isProminent: true) {
                    model.prepareAvailableUpdate()
                }
                .help(Text(verbatim: String(localized: "Downloads Markode \(newer.version.releaseVersionString)")))
            }
        } else if let ready = readyUpdate {
            HStack(spacing: 8) {
                VersionRecheckIconButton(
                    isChecking: checker.isChecking,
                    isDisabled: checker.state == .unsupported || isUpdaterBusy
                ) {
                    Task { await checker.checkNow() }
                }
                VersionActionCapsuleButton("Restart now", isProminent: true) {
                    model.installUpdateNow()
                }
                .help(Text(verbatim: String(localized: "Installs Markode \(ready.version.releaseVersionString) and relaunches")))
            }
        } else if let update = newerAvailableUpdate, !isUpdaterBusy {
            HStack(spacing: 8) {
                VersionRecheckIconButton(
                    isChecking: checker.isChecking,
                    isDisabled: checker.state == .unsupported || isUpdaterBusy
                ) {
                    Task { await checker.checkNow() }
                }
                if case .failed(.destinationNotWritable) = updater.phase {
                    // Downloading again cannot help: Markode may not replace itself in this folder.
                    VersionActionCapsuleButton("Open Download Page", isProminent: true) {
                        NSWorkspace.shared.open(MarkodeUpdates.releasesURL)
                    }
                } else {
                    VersionActionCapsuleButton(
                        updater.phase.localizedErrorMessage != nil ? "Retry download" : "Download update",
                        isProminent: true
                    ) {
                        model.prepareAvailableUpdate()
                    }
                    .help(Text(verbatim: String(localized: "Downloads Markode \(update.version.releaseVersionString)")))
                }
            }
        } else if case .downloading(let fraction) = updater.phase {
            let clamped = min(max(fraction, 0), 1)
            Text(verbatim: clamped.formatted(.percent.precision(.fractionLength(0))))
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
                .frame(height: 29)
        } else if updater.phase == .verifying || updater.phase == .installing {
            VersionActionCapsuleButton(
                updater.phase == .verifying ? "Verifying…" : "Installing…",
                isProminent: false,
                isDisabled: true
            ) {}
        } else {
            VersionActionCapsuleButton(
                checker.isChecking ? "Checking…" : "Check for updates",
                isProminent: false,
                isDisabled: checker.isChecking || checker.state == .unsupported || isUpdaterBusy
            ) {
                Task { await checker.checkNow() }
            }
        }
    }

    // MARK: - Layer 2A: Unified Full-Width Release Notes Stream

    @ViewBuilder
    private func releaseNotesTray(
        availableUpdate: AvailableUpdate?,
        currentNotes: String,
        hasCurrentNotes: Bool,
        currentDigest: ReleaseNotesDigest,
        availableNotes: String,
        hasAvailableNotes: Bool,
        availableDigest: ReleaseNotesDigest
    ) -> some View {
        let canSwitchNotes = hasAvailableNotes && hasCurrentNotes
        let displayingIncoming = hasAvailableNotes && (!showingInstalledNotes || !hasCurrentNotes)
        let activeNotes = displayingIncoming ? availableNotes : currentNotes
        let activeDigest = displayingIncoming ? availableDigest : currentDigest
        let title: String = if displayingIncoming, let update = availableUpdate {
            String(localized: "What's new in \(update.version.releaseVersionString)")
        } else if matchingJustUpdatedNotice != nil {
            String(localized: "New in \(installedVersionText)")
        } else {
            String(localized: "What's new in \(installedVersionText)")
        }
        let summary = categorySummary(for: activeDigest) ?? ""

        ColophonMistDisclosureTray(
            title: title,
            summary: summary,
            isExpanded: isReleaseNotesExpanded
        ) {
            let willCollapse = isReleaseNotesExpanded
            withAnimation(toggleAnimation) {
                isReleaseNotesExpanded.toggle()
            }
            if willCollapse && !displayingIncoming && hasCurrentNotes && matchingJustUpdatedNotice != nil {
                updater.dismissJustUpdated()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                MarkodeReleaseNotesStreamView(
                    digest: activeDigest,
                    fallbackNotes: activeNotes
                )

                HStack(alignment: .center, spacing: 12) {
                    if displayingIncoming, let update = availableUpdate {
                        Text(verbatim: verificationSummary(for: update))
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(Theme.inkSecondary.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 14) {
                        if canSwitchNotes, let update = availableUpdate {
                            Button {
                                let leavingInstalled = !displayingIncoming
                                withAnimation(toggleAnimation) {
                                    showingInstalledNotes.toggle()
                                }
                                if leavingInstalled && hasCurrentNotes && matchingJustUpdatedNotice != nil {
                                    updater.dismissJustUpdated()
                                }
                            } label: {
                                Text(
                                    verbatim: displayingIncoming
                                        ? (
                                            matchingJustUpdatedNotice != nil
                                                ? String(localized: "View new in \(installedVersionText)")
                                                : String(localized: "View \(installedVersionText) notes")
                                        )
                                        : String(localized: "Back to \(update.version.releaseVersionString)")
                                )
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                        }

                        if displayingIncoming, let update = availableUpdate {
                            CircleGoTextLink(
                                "Release notes",
                                destination: MarkodeUpdates.releasesURL.appending(
                                    path: "tag/v\(update.version.releaseVersionString)"
                                ),
                                help: "Open the release on GitHub"
                            )
                        } else {
                            CircleGoTextLink(
                                "All release notes",
                                destination: MarkodeUpdates.releasesURL,
                                help: "View all releases on GitHub"
                            )
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func verificationSummary(for update: AvailableUpdate) -> String {
        let isReady: Bool = if case .ready(let ready) = updater.phase {
            ready.version == update.version
        } else {
            false
        }
        let status = isReady
            ? String(localized: "Signature & SHA-256 verified")
            : String(localized: "Signed disk image · Signature & SHA-256 checked on install")
        guard update.feed.size > 0 else { return status }
        return "\(status) · \(Self.formattedByteCount(update.feed.size))"
    }

    private func categorySummary(for digest: ReleaseNotesDigest) -> String? {
        guard digest.isStructuredOnly else { return nil }
        var parts: [String] = []
        let newFeatures = digest.count(for: .newFeatures)
        if newFeatures > 0 {
            parts.append(
                newFeatures == 1
                    ? String(localized: "1 new feature")
                    : String(localized: "\(newFeatures) new features")
            )
        }
        let bugFixes = digest.count(for: .bugFixes)
        if bugFixes > 0 {
            parts.append(
                bugFixes == 1
                    ? String(localized: "1 fix")
                    : String(localized: "\(bugFixes) fixes")
            )
        }
        let refinements = digest.count(for: .refinements)
        if refinements > 0 {
            parts.append(
                refinements == 1
                    ? String(localized: "1 refinement")
                    : String(localized: "\(refinements) refinements")
            )
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Layer 2B: Update Preferences Tray

    private var updatePreferencesTray: some View {
        @Bindable var preferences = model.preferences
        let autoSummary = preferences.autoUpdateEnabled
            ? String(localized: "Automatic updates")
            : String(localized: "Manual checks")
        let summary = "\(autoSummary) · \(preferences.updateChannel.displayName)"
        let autoDetailKey: LocalizedStringKey = preferences.autoUpdateEnabled
            ? "Markode checks for updates shortly after launch and every few hours."
            : "Markode only checks for updates when you ask."

        return ColophonMistDisclosureTray(
            title: String(localized: "Update preferences"),
            summary: summary,
            isExpanded: isPreferencesExpanded
        ) {
            withAnimation(toggleAnimation) {
                isPreferencesExpanded.toggle()
            }
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatically update")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                        Text(autoDetailKey)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if preferences.autoUpdateEnabled {
                            Text("Downloads new versions in the background and installs them while you're away.")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Theme.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 12)

                    Toggle("", isOn: $preferences.autoUpdateEnabled)
                        .labelsHidden()
                        .toggleStyle(MarkodeSwitchStyle())
                        .accessibilityLabel(Text("Automatically update"))
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 12) {
                        Text("Update channel")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.inkPrimary)
                        Spacer(minLength: 12)
                        UpdateChannelSegmentControl(selection: $preferences.updateChannel)
                            .overlay {
                                if contrast == .increased {
                                    Capsule(style: .continuous)
                                        .strokeBorder(Theme.inkSecondary, lineWidth: 1)
                                        .allowsHitTesting(false)
                                }
                            }
                            .disabled(isUpdaterBusy)
                            .accessibilityLabel(Text("Update channel"))
                    }

                    Text(verbatim: preferences.updateChannel.detail(runningVersion: checker.currentVersion))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Layer 2C: License Tray

    private var creditsTray: some View {
        ColophonMistDisclosureTray(
            title: String(localized: "License"),
            summary: "MITNC-1.0",
            isExpanded: isCreditsExpanded
        ) {
            withAnimation(toggleAnimation) {
                isCreditsExpanded.toggle()
            }
        } content: {
            MarkodeCreditsDisclosureContent()
        }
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

    private var installedBuildText: String {
        if let version = checker.currentVersion {
            return String(version.build)
        }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    private var readyUpdate: AvailableUpdate? {
        if case .ready(let update) = updater.phase {
            return update
        }
        return nil
    }

    private var checkerAvailableUpdate: AvailableUpdate? {
        if case .available(let update) = checker.state {
            return update
        }
        return nil
    }

    private var newerAvailableUpdate: AvailableUpdate? {
        guard let available = checkerAvailableUpdate else { return nil }
        if let ready = readyUpdate, available.version <= ready.version {
            return nil
        }
        return available
    }

    private var activeAvailableUpdate: AvailableUpdate? {
        newerAvailableUpdate ?? readyUpdate
    }

    private var matchingJustUpdatedNotice: UpdateNotice? {
        guard let notice = updater.justUpdated,
              ReleaseNotesDigest.matchesInstalledVersion(
                  notice.version,
                  installed: checker.currentVersion,
                  fallbackVersionText: installedVersionText
              ) else {
            return nil
        }
        return notice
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
        if let notice = matchingJustUpdatedNotice,
           !notice.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return notice.notes
        }
        return nil
    }

    private func cleanedVersionString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private static func parseISO8601Date(_ raw: String?) -> Date? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return iso8601WithFractional.date(from: raw) ?? iso8601Standard.date(from: raw)
    }

    private static func formattedByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// Track the actual hosting window, including capture, minimization and full occlusion.
private struct UpdateWindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Observer {
        let observer = Observer()
        observer.visibility = $isVisible
        return observer
    }

    func updateNSView(_ nsView: Observer, context: Context) {
        nsView.visibility = $isVisible
    }

    final class Observer: NSView {
        var visibility: Binding<Bool>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(refresh(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: window
                )
            }
            refresh(nil)
        }

        @objc private func refresh(_ notification: Notification?) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let visible = window?.isVisible == true && window?.occlusionState.contains(.visible) == true
                if visibility?.wrappedValue != visible { visibility?.wrappedValue = visible }
            }
        }
    }
}

// MARK: - Supporting Header Controls

private struct AboutSlimProgressBar: View {
    let fraction: Double
    var trackHeight: CGFloat = 3

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(ColophonTheme.overlay(0.10))
                if clamped > 0 {
                    Capsule(style: .continuous)
                        .fill(Theme.accent)
                        .frame(width: max(trackHeight, width * CGFloat(clamped)))
                        .animation(reduceMotion ? nil : .linear(duration: 0.08), value: clamped)
                }
            }
        }
        .frame(height: trackHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Updating Markode"))
        .accessibilityValue(Text(verbatim: clamped.formatted(.percent.precision(.fractionLength(0)))))
    }
}

private struct AboutIndeterminateSlimProgressBar: View {
    let isWindowVisible: Bool
    var trackHeight: CGFloat = 3

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || !isWindowVisible)) { timeline in
            let phase = reduceMotion
                ? 0.35
                : (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6)) / 1.6
            GeometryReader { proxy in
                let width = proxy.size.width
                let segmentWidth = max(24, width * 0.36)
                let offsetX = reduceMotion
                    ? (width - segmentWidth) * 0.5
                    : -segmentWidth + (width + segmentWidth) * CGFloat(phase)
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(ColophonTheme.overlay(0.10))
                    Capsule(style: .continuous)
                        .fill(Theme.accent.opacity(0.85))
                        .frame(width: segmentWidth)
                        .offset(x: offsetX)
                }
                .clipShape(Capsule(style: .continuous))
            }
        }
        .frame(height: trackHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Updating Markode"))
    }
}

private struct VersionActionCapsuleButton: View {
    let title: LocalizedStringKey
    let isProminent: Bool
    var isDisabled = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    init(
        _ title: LocalizedStringKey,
        isProminent: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isProminent = isProminent
        self.isDisabled = isDisabled
        self.action = action
    }

    var body: some View {
        let shape = Capsule(style: .continuous)
        let activeHover = isHovering && !isDisabled

        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(
                    isProminent
                        ? Theme.onAccent
                        : Theme.inkPrimary.opacity(activeHover ? 1.0 : 0.92)
                )
                .padding(.horizontal, isProminent ? 14 : 13)
                .frame(height: 29)
                .background {
                    if isProminent {
                        shape
                            .fill(activeHover ? Theme.accentHover : Theme.accent)
                    } else {
                        shape
                            .fill(activeHover ? Theme.controlHover : Theme.controlFill)
                            .overlay {
                                shape.strokeBorder(Theme.hairline, lineWidth: 0.5)
                            }
                    }
                }
                .contentShape(shape)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovering)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
        .pointerStyle(.default)
    }
}

private struct VersionRecheckIconButton: View {
    let isChecking: Bool
    var isDisabled = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let activeHover = isHovering && !isChecking && !isDisabled

        Button(action: action) {
            Group {
                if isChecking {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.72)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary.opacity(activeHover ? 0.96 : 0.72))
                }
            }
            .frame(width: 29, height: 29)
            .background {
                Circle()
                    .fill(activeHover ? Theme.controlHover : Theme.controlFill)
                    .overlay {
                        Circle().strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
            }
            .contentShape(Circle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovering)
        }
        .buttonStyle(.plain)
        .disabled(isChecking || isDisabled)
        .opacity(isChecking || isDisabled ? 0.55 : 1.0)
        .onHover { hovering in
            guard isHovering != hovering else { return }
            isHovering = hovering
        }
        .pointerStyle(.default)
        .help(Text(isChecking ? "Checking…" : "Check for updates"))
        .accessibilityLabel(Text(isChecking ? "Checking…" : "Check for updates"))
    }
}
