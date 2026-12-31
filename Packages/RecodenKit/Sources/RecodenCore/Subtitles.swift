import Foundation
import NaturalLanguage

public enum TextEncoding: String, Codable, CaseIterable, Sendable {
    case utf8, utf16, gb18030, big5, shiftJIS, eucKR, latin1, windows1251

    public var title: String {
        switch self {
        case .utf8: "Unicode (UTF-8)"
        case .utf16: "Unicode (UTF-16)"
        case .gb18030: "GB18030"
        case .big5: "Big5"
        case .shiftJIS: "Shift-JIS"
        case .eucKR: "EUC-KR"
        case .latin1: "Latin-1"
        case .windows1251: "Windows-1251"
        }
    }
    public var encoding: String.Encoding {
        func cf(_ value: CFStringEncodings) -> String.Encoding { .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(value.rawValue))) }
        return switch self {
        case .utf8: .utf8
        case .utf16: .utf16
        case .gb18030: cf(.GB_18030_2000)
        case .big5: cf(.big5)
        case .shiftJIS: .shiftJIS
        case .eucKR: cf(.EUC_KR)
        case .latin1: .windowsCP1252
        case .windows1251: .windowsCP1251
        }
    }
}

public struct Sidecar: Codable, Hashable, Sendable, Identifiable {
    public var id: String { url.absoluteString }
    public var url: URL
    /// ISO 639-2, or nil if unknown.
    public var language: String?
    public init(url: URL, language: String?) { self.url = url; self.language = language }
}

public enum SubtitleFinder {
    /// Files next to a film with the same name, such as film.srt and film.zh-Hans.ass.
    public static func sidecars(for media: URL, settings: Settings.Subtitles) -> [Sidecar] {
        guard settings.detectsFiles, FileTypes.kind(of: media) == .video else { return [] }
        let stem = media.deletingPathExtension().lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: media.deletingLastPathComponent().filePath)) ?? []
        return names.sorted().compactMap { name -> Sidecar? in
            guard let suffix = suffix(of: name, after: stem) else { return nil }
            let url = media.deletingLastPathComponent().appending(path: name)
            return Sidecar(url: url, language: language(suffix: suffix, url: url, settings: settings))
        }
    }

    /// "film.zh-Hans.srt" → "zh-Hans", "film.srt" → "", and nil for files that belong to something else.
    static func suffix(of name: String, after stem: String) -> String? {
        let file = name as NSString
        guard !name.hasPrefix("."), FileTypes.subtitle.contains(file.pathExtension.lowercased()) else { return nil }
        let base = file.deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
        let wanted = stem.precomposedStringWithCanonicalMapping.lowercased()
        if base == wanted { return "" }
        guard base.hasPrefix(wanted + ".") || base.hasPrefix(wanted + "_") || base.hasPrefix(wanted + "-") else { return nil }
        let rest = String(base.dropFirst(wanted.count + 1))
        // "film-2.srt" is about another film. A language, or words like "forced", are about this one.
        return rest.split(whereSeparator: { $0 == "." || $0 == "_" }).contains { code(for: String($0)) != nil } ? rest : nil
    }

    static func language(suffix: String, url: URL, settings: Settings.Subtitles) -> String? {
        let fallback = settings.language.isEmpty ? nil : settings.language
        for part in suffix.split(whereSeparator: { $0 == "." || $0 == "_" }) { if let code = code(for: String(part)) { return code } }
        guard settings.detectsLanguage, let data = try? Data(contentsOf: url), let text = decode(data, fallback: settings.encoding) else { return fallback }
        return detect(text) ?? fallback
    }

    static func detect(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isNewline).filter { !$0.contains("-->") && !$0.allSatisfy(\.isNumber) }.prefix(200).joined(separator: " ")
            .replacingOccurrences(of: #"\{[^}]*\}|<[^>]*>|^Dialogue:([^,]*,){9}"#, with: " ", options: .regularExpression)
        guard words.count > 8 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(words)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence > 0.5 else { return nil }
        return code(for: language.rawValue)
    }

    /// Turns zh-Hans, zh, chs, chi, eng and so on into the three-letter codes that containers use.
    public static func code(for tag: String) -> String? {
        let tag = tag.lowercased()
        let names = ["chs": "chi", "cht": "chi", "sc": "chi", "tc": "chi", "gb": "chi", "big5": "chi", "zho": "chi", "chi": "chi", "简体": "chi", "繁体": "chi", "繁體": "chi", "中文": "chi", "chinese": "chi",
                     "english": "eng", "japanese": "jpn", "jp": "jpn", "日本語": "jpn", "korean": "kor", "fre": "fre", "fra": "fre", "ger": "ger", "deu": "ger", "spanish": "spa", "french": "fre", "german": "ger"]
        if let known = names[tag] { return known }
        let base = String(tag.split(separator: "-").first ?? "")
        let common = ["zh": "chi", "en": "eng", "ja": "jpn", "ko": "kor", "fr": "fre", "de": "ger", "es": "spa", "it": "ita", "pt": "por", "ru": "rus", "ar": "ara", "vi": "vie", "th": "tha", "id": "ind", "tr": "tur", "nl": "dut", "pl": "pol",
                      "sv": "swe", "uk": "ukr", "hi": "hin", "el": "gre", "he": "heb", "cs": "cze", "da": "dan", "fi": "fin", "nb": "nor", "no": "nor", "hu": "hun", "ro": "rum"]
        if let code = common[base] { return code }
        return common.values.contains(tag) ? tag : nil
    }

    /// Reads text of unknown encoding. UTF-8 is recognized with certainty; for the rest the user's
    /// choice in Settings comes first, then a guess.
    public static func decode(_ data: Data, fallback: TextEncoding) -> String? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        if fallback != .utf8, let text = String(data: data, encoding: fallback.encoding) { return text }
        var result: NSString?
        let guesses = [TextEncoding.gb18030, .big5, .shiftJIS, .eucKR, .windows1251, .latin1].map { NSNumber(value: $0.encoding.rawValue) }
        let found = NSString.stringEncoding(for: data, encodingOptions: [.suggestedEncodingsKey: guesses, .useOnlySuggestedEncodingsKey: true, .allowLossyKey: false], convertedString: &result, usedLossyConversion: nil)
        return found == 0 ? nil : result as String?
    }
}
