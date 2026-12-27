import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case traditionalChinese = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"

    static let storageKey = "appLanguage"

    var title: String {
        switch self {
        case .system: AppText.string("跟随系统")
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        case .traditionalChinese: "繁體中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        }
    }

    var locale: Locale {
        guard self == .system else { return Locale(identifier: rawValue) }
        let choices = Self.allCases.filter { $0 != .system }.map(\.rawValue)
        let match = Bundle.preferredLocalizations(from: choices, forPreferences: Locale.preferredLanguages).first
        return Locale(identifier: match ?? Self.simplifiedChinese.rawValue)
    }

    static var selected: AppLanguage {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .system
    }
}

enum AppText {
    // Resolve labels that cross a String-based boundary, such as AppKit controls.
    static func string(_ key: String, locale: Locale = AppLanguage.selected.locale) -> String {
        let language = locale.identifier
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = AppLanguage.selected.locale
        return String(localized: resource)
    }
}
