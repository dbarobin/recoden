import Foundation
import Observation

public enum AppLanguage: String, CaseIterable, Codable, Sendable { case system, zhHans = "zh-Hans", en }
public enum AppAppearance: String, CaseIterable, Codable, Sendable { case system, light, dark }

/// Strings in the language chosen in Settings, which can differ from the system's.
/// Reading one inside a SwiftUI view makes the view update when the language changes.
@MainActor @Observable
public final class L10n {
    public static let shared = L10n()

    public private(set) var locale: Locale = .current
    private var bundle: Bundle = .main

    public func use(_ language: AppLanguage) {
        let code = language == .system
            ? Bundle.preferredLocalizations(from: ["en", "zh-Hans"], forPreferences: Locale.preferredLanguages).first ?? "en"
            : language.rawValue
        bundle = Self.bundle(code) ?? .main
        locale = Locale(identifier: code)
    }

    private static func bundle(_ code: String) -> Bundle? { Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) }
    private static let all = ["en", "zh-Hans"].compactMap { bundle($0) }

    public func string(_ key: String, _ arguments: [any CVarArg]) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return arguments.isEmpty ? format : String(format: format, locale: locale, arguments: arguments)
    }

    /// The string in every language, so that a search finds "字幕" and "subtitle" alike.
    public func everyLanguage(_ key: String) -> String { Self.all.map { $0.localizedString(forKey: key, value: nil, table: nil) }.joined(separator: " ") }
}

@MainActor
public func tr(_ key: String, _ arguments: any CVarArg...) -> String { L10n.shared.string(key, arguments) }
