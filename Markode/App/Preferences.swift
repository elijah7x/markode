import AppUpdateKit
import CoreGraphics
import Foundation
import MarkodeCore
import Observation

nonisolated enum WorkspaceLayout: String, CaseIterable, Hashable, Sendable {
    case grid
    case list
}

nonisolated enum TivanoTarget: String, CaseIterable, Hashable, Sendable {
    case automatic
    case release
    case preview
    case dev

    var displayName: String {
        switch self {
        case .automatic:
            String(localized: "Automatic")
        case .release:
            TivanoEdition.release.displayName
        case .preview:
            TivanoEdition.preview.displayName
        case .dev:
            TivanoEdition.dev.displayName
        }
    }

    var editions: [TivanoEdition] {
        switch self {
        case .automatic:
            TivanoEdition.allCases
        case .release:
            [.release]
        case .preview:
            [.preview]
        case .dev:
            [.dev]
        }
    }
}

nonisolated enum PromptLanguageSetting: String, CaseIterable, Hashable, Sendable {
    case system
    case zhHans
    case en

    var displayName: String {
        switch self {
        case .system:
            String(localized: "Follow System")
        case .zhHans:
            "简体中文"
        case .en:
            "English"
        }
    }

    var resolved: PromptLanguage {
        switch self {
        case .system:
            PromptLanguage.preferred()
        case .zhHans:
            .zhHans
        case .en:
            .en
        }
    }
}

nonisolated enum RetentionPeriod: String, CaseIterable, Hashable, Sendable {
    case oneDay
    case threeDays
    case sevenDays
    case never

    var displayName: String {
        switch self {
        case .oneDay:
            String(localized: "1 Day")
        case .threeDays:
            String(localized: "3 Days")
        case .sevenDays:
            String(localized: "7 Days")
        case .never:
            String(localized: "Never")
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .oneDay:
            86_400
        case .threeDays:
            259_200
        case .sevenDays:
            604_800
        case .never:
            nil
        }
    }
}

@Observable
final class Preferences {
    private enum Keys {
        static let hotkeyEnabled = "markode.hotkeyEnabled"
        static let hotkey = "markode.hotkey"
        static let floatingButtonEnabled = "markode.floatingButtonEnabled"
        static let floatingButtonOrigin = "markode.floatingButtonOrigin"
        static let tivanoTarget = "markode.tivanoTarget"
        static let deliveryTarget = "markode.deliveryTarget"
        static let activateTivanoAfterSend = "markode.activateTivanoAfterSend"
        static let promptLanguage = "markode.promptLanguage"
        static let legacyShowDelivered = "markode.showDelivered"
        static let legacyRetention = "markode.retention"
        static let autoDiscard = "markode.autoDiscard"
        static let autoUpdateEnabled = "markode.autoUpdateEnabled"
        static let workspaceLayout = "markode.workspaceLayout"
    }

    private let defaults: UserDefaults

    var hotkeyEnabled: Bool = true {
        didSet { defaults.set(hotkeyEnabled, forKey: Keys.hotkeyEnabled) }
    }

    var hotkey: Shortcut = .defaultMark {
        didSet {
            if let data = try? JSONEncoder().encode(hotkey) {
                defaults.set(data, forKey: Keys.hotkey)
            }
        }
    }

    var floatingButtonEnabled: Bool = false {
        didSet { defaults.set(floatingButtonEnabled, forKey: Keys.floatingButtonEnabled) }
    }

    var floatingButtonOrigin: CGPoint? = nil {
        didSet {
            if let origin = floatingButtonOrigin {
                defaults.set(["x": Double(origin.x), "y": Double(origin.y)], forKey: Keys.floatingButtonOrigin)
            } else {
                defaults.removeObject(forKey: Keys.floatingButtonOrigin)
            }
        }
    }

    var tivanoTarget: TivanoTarget = .automatic {
        didSet { defaults.set(tivanoTarget.rawValue, forKey: Keys.tivanoTarget) }
    }

    var selectedDeliveryTarget: DeliveryTarget = .tivano {
        didSet {
            if let data = try? JSONEncoder().encode(selectedDeliveryTarget) {
                defaults.set(data, forKey: Keys.deliveryTarget)
            }
        }
    }

    var activateTivanoAfterSend: Bool = true {
        didSet { defaults.set(activateTivanoAfterSend, forKey: Keys.activateTivanoAfterSend) }
    }

    var promptLanguage: PromptLanguageSetting = .system {
        didSet { defaults.set(promptLanguage.rawValue, forKey: Keys.promptLanguage) }
    }

    var retention: RetentionPeriod = .sevenDays {
        didSet { defaults.set(retention.rawValue, forKey: Keys.autoDiscard) }
    }

    var autoUpdateEnabled: Bool = true {
        didSet { defaults.set(autoUpdateEnabled, forKey: Keys.autoUpdateEnabled) }
    }

    var updateChannel: UpdateChannel = .stable {
        didSet { defaults.set(updateChannel.rawValue, forKey: MarkodeUpdates.defaultsKeys.channel) }
    }

    var workspaceLayout: WorkspaceLayout = .grid {
        didSet { defaults.set(workspaceLayout.rawValue, forKey: Keys.workspaceLayout) }
    }

    init(
        defaults: UserDefaults = .standard,
        hasExistingPool: Bool = FileManager.default.fileExists(
            atPath: FragmentStore.defaultRoot().appendingPathComponent("pool.json").path
        )
    ) {
        self.defaults = defaults
        let hadPriorInstall = hasExistingPool
            || defaults.object(forKey: Keys.legacyRetention) != nil
            || defaults.object(forKey: Keys.hotkeyEnabled) != nil
            || defaults.object(forKey: Keys.hotkey) != nil
            || defaults.object(forKey: Keys.floatingButtonEnabled) != nil
            || defaults.object(forKey: Keys.floatingButtonOrigin) != nil
            || defaults.object(forKey: Keys.tivanoTarget) != nil
            || defaults.object(forKey: Keys.deliveryTarget) != nil
            || defaults.object(forKey: Keys.activateTivanoAfterSend) != nil
            || defaults.object(forKey: Keys.promptLanguage) != nil
            || defaults.object(forKey: Keys.legacyShowDelivered) != nil

        if defaults.object(forKey: Keys.hotkeyEnabled) != nil {
            self.hotkeyEnabled = defaults.bool(forKey: Keys.hotkeyEnabled)
        }

        if let data = defaults.data(forKey: Keys.hotkey),
           let decoded = try? JSONDecoder().decode(Shortcut.self, from: data) {
            self.hotkey = decoded
        }

        if defaults.object(forKey: Keys.floatingButtonEnabled) != nil {
            self.floatingButtonEnabled = defaults.bool(forKey: Keys.floatingButtonEnabled)
        }

        if let dict = defaults.dictionary(forKey: Keys.floatingButtonOrigin) as? [String: Double],
           let x = dict["x"],
           let y = dict["y"] {
            self.floatingButtonOrigin = CGPoint(x: x, y: y)
        }

        if let raw = defaults.string(forKey: Keys.tivanoTarget),
           let target = TivanoTarget(rawValue: raw) {
            self.tivanoTarget = target
        }

        if let data = defaults.data(forKey: Keys.deliveryTarget),
           let decoded = try? JSONDecoder().decode(DeliveryTarget.self, from: data) {
            self.selectedDeliveryTarget = decoded
        }

        if defaults.object(forKey: Keys.activateTivanoAfterSend) != nil {
            self.activateTivanoAfterSend = defaults.bool(forKey: Keys.activateTivanoAfterSend)
        }

        if let raw = defaults.string(forKey: Keys.promptLanguage),
           let setting = PromptLanguageSetting(rawValue: raw) {
            self.promptLanguage = setting
        }

        if let raw = defaults.string(forKey: Keys.autoDiscard),
           let period = RetentionPeriod(rawValue: raw) {
            self.retention = period
        } else if hadPriorInstall {
            // Existing installations previously guaranteed staged marks were never auto-removed
            // and defaulted delivered retention to 30 days; preserve everything until explicitly chosen.
            self.retention = .never
            defaults.set(RetentionPeriod.never.rawValue, forKey: Keys.autoDiscard)
        }

        if defaults.object(forKey: Keys.autoUpdateEnabled) != nil {
            self.autoUpdateEnabled = defaults.bool(forKey: Keys.autoUpdateEnabled)
        }

        self.updateChannel = UpdateChannel.resolved(
            from: defaults.string(forKey: MarkodeUpdates.defaultsKeys.channel),
            fallback: MarkodeUpdates.bundleAppVersion(.main)?.channel ?? .stable
        )

        if let raw = defaults.string(forKey: Keys.workspaceLayout),
           let layout = WorkspaceLayout(rawValue: raw) {
            self.workspaceLayout = layout
        }
    }
}
