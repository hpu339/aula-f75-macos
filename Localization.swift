import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    static var systemDefault: AppLanguage {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? .simplifiedChinese : .english
    }
}

final class LocalizationSettings: ObservableObject {
    static let shared = LocalizationSettings()

    @Published var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "uiLanguage") }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: "uiLanguage").flatMap(AppLanguage.init(rawValue:))
        language = saved ?? .systemDefault
    }
}

enum L10n {
    private static let chineseBundle: Bundle = {
        guard let path = Bundle.main.path(forResource: "zh-Hans", ofType: "lproj") else { return .main }
        return Bundle(path: path) ?? .main
    }()

    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        let format = LocalizationSettings.shared.language == .simplifiedChinese
            ? chineseBundle.localizedString(forKey: key, value: key, table: nil)
            : key
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: LocalizationSettings.shared.language.locale, arguments: arguments)
    }
}
