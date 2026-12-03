import Foundation

enum AppLanguage: String, CaseIterable {
    case system, en, ja

    var title: String {
        switch self {
        case .system: return L10n.text("language.system")
        case .en: return "English"
        case .ja: return "日本語"
        }
    }
}

/// The menu and dialogs resolve strings on the main thread when presenting them.
final class L10n {
    static let preferenceKey = "menuLanguage"
    static var current = L10n(defaults: .standard, resources: resourceBundle)

    private let defaults: UserDefaults
    private let preferences: () -> [String]
    private let catalogs: [String: Bundle]

    init(defaults: UserDefaults, resources: Bundle, preferences: @escaping () -> [String] = { Locale.preferredLanguages }) {
        self.defaults = defaults
        self.preferences = preferences
        catalogs = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.compactMap { language in
            guard language != .system,
                  let url = resources.url(forResource: language.rawValue, withExtension: "lproj"),
                  let bundle = Bundle(url: url) else { return nil }
            return (language.rawValue, bundle)
        })
    }

    var selection: AppLanguage {
        get { defaults.string(forKey: Self.preferenceKey).flatMap(AppLanguage.init(rawValue:)) ?? .system }
        set {
            if newValue == .system {
                defaults.removeObject(forKey: Self.preferenceKey)
            } else {
                defaults.set(newValue.rawValue, forKey: Self.preferenceKey)
            }
        }
    }

    var language: String {
        let selected = selection
        if selected != .system { return selected.rawValue }
        return Bundle.preferredLocalizations(from: catalogs.keys.sorted(), forPreferences: preferences() + ["en"])
            .first ?? "en"
    }

    var locale: Locale {
        let language = self.language
        if selection == .system, Locale.current.language.languageCode?.identifier == language { return .current }
        return Locale(identifier: language)
    }

    static var resourceBundle: Bundle {
        if Bundle.main.url(forResource: "en", withExtension: "lproj") != nil { return .main }
        #if SWIFT_PACKAGE
        return .module
        #else
        return .main
        #endif
    }

    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        let current = Self.current
        let english = current.catalogs["en"]?.localizedString(forKey: key, value: nil, table: nil) ?? key
        let format = current.catalogs[current.language]?.localizedString(forKey: key, value: english, table: nil)
            ?? english
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: current.locale, arguments: arguments)
    }
}
