import CoreGraphics
import Foundation
import MarkodeCore
import Observation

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

@Observable
final class Preferences {
    private enum Keys {
        static let hotkeyEnabled = "markode.hotkeyEnabled"
        static let hotkey = "markode.hotkey"
        static let floatingButtonEnabled = "markode.floatingButtonEnabled"
        static let floatingButtonOrigin = "markode.floatingButtonOrigin"
        static let tivanoTarget = "markode.tivanoTarget"
        static let activateTivanoAfterSend = "markode.activateTivanoAfterSend"
        static let promptLanguage = "markode.promptLanguage"
        static let showDelivered = "markode.showDelivered"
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

    var activateTivanoAfterSend: Bool = true {
        didSet { defaults.set(activateTivanoAfterSend, forKey: Keys.activateTivanoAfterSend) }
    }

    var promptLanguage: PromptLanguageSetting = .system {
        didSet { defaults.set(promptLanguage.rawValue, forKey: Keys.promptLanguage) }
    }

    var showDelivered: Bool = false {
        didSet { defaults.set(showDelivered, forKey: Keys.showDelivered) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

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

        if defaults.object(forKey: Keys.activateTivanoAfterSend) != nil {
            self.activateTivanoAfterSend = defaults.bool(forKey: Keys.activateTivanoAfterSend)
        }

        if let raw = defaults.string(forKey: Keys.promptLanguage),
           let setting = PromptLanguageSetting(rawValue: raw) {
            self.promptLanguage = setting
        }

        if defaults.object(forKey: Keys.showDelivered) != nil {
            self.showDelivered = defaults.bool(forKey: Keys.showDelivered)
        }
    }
}
