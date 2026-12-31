import AppKit
import Foundation
import RecodenCore
import RecodenEngine
import Testing
@testable import RecodenUI

private let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL

/// Red, crimson, coral, pink and magenta. Grays have no hue worth judging.
private func isRed(_ red: Double, _ green: Double, _ blue: Double) -> Bool {
    let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
    guard high > 0.15, delta / high > 0.2 else { return false }
    let hue = high == red ? 60 * (green - blue) / delta : high == green ? 120 + 60 * (blue - red) / delta : 240 + 60 * (red - green) / delta
    let angle = (hue + 360).truncatingRemainder(dividingBy: 360)
    return angle < 20 || angle > 285
}
private func parts(_ hex: UInt32) -> (Double, Double, Double) { (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255) }

private func files(_ extensions: Set<String>, in folders: [String] = ["App", "CLI", "Packages/RecodenKit/Sources", "assets"]) -> [URL] {
    folders.flatMap { folder in
        (FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { extensions.contains($0.pathExtension) }
    }
}

struct DesignTests {
    @Test func theDetectorKnowsRed() {
        for hex: UInt32 in [0xFF3B30, 0xEF4444, 0xE11D48, 0xFF7F50, 0xFF69B4, 0xFF00FF, 0x8B0000] { let c = parts(hex); #expect(isRed(c.0, c.1, c.2)) }
    }

    @Test func noTokenIsRed() {
        for (name, token) in Theme.Tokens.all { for hex in [token.light, token.dark] { let c = parts(hex); #expect(!isRed(c.0, c.1, c.2), "\(name)") } }
    }

    @Test func noRedInSources() throws {
        #expect(files(["swift"]).count > 30)
        for file in files(["swift", "svg"]) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: /(?:0x|#)([0-9A-Fa-f]{6})\b/) { let c = parts(UInt32(match.1, radix: 16)!); #expect(!isRed(c.0, c.1, c.2), "\(file.lastPathComponent) \(match.0)") }
            #expect(!text.contains(/\.(red|pink|systemRed|systemPink|magenta)\b/), "\(file.lastPathComponent)")
            #expect(!text.contains(/role: \.destructive|badgeLabel/), "\(file.lastPathComponent) uses a control that macOS draws in red")
        }
    }

    @Test func noRedPixels() throws {
        let images = files(["png"])
        #expect(images.count >= 10)
        for file in images {
            let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
            let step = max(1, bitmap.pixelsWide / 128)
            pixels: for x in stride(from: 0, to: bitmap.pixelsWide, by: step) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: step) {
                    guard let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.2 else { continue }
                    if isRed(color.redComponent, color.greenComponent, color.blueComponent) { Testing.Issue.record("\(file.lastPathComponent) at \(x), \(y)"); break pixels }
                }
            }
        }
    }

    /// WCAG AA for text: 4.5 to 1.
    @Test func textIsReadable() {
        func luminance(_ hex: UInt32) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let c = parts(hex)
            return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
        }
        func ratio(_ a: UInt32, _ b: UInt32) -> Double { let x = luminance(a), y = luminance(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        for (text, back) in Theme.Tokens.pairs {
            #expect(ratio(text.light, back.light) >= 4.5, "\(String(text.light, radix: 16)) on \(String(back.light, radix: 16))")
            #expect(ratio(text.dark, back.dark) >= 4.5, "\(String(text.dark, radix: 16)) on \(String(back.dark, radix: 16))")
        }
    }
}

struct PromiseTests {
    /// No shell, no statistics, no paths of a particular user.
    @Test func sourcesKeepTheirPromises() throws {
        for file in files(["swift"]) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains(/\/(ba|z|)sh"|osascript"[^\n]*\\\(/), "\(file.lastPathComponent) starts a shell or builds a script from text")
            #expect(!text.contains(/(?i)analytics|sentry|firebase|mixpanel|telemetryd/), "\(file.lastPathComponent)")
            #expect(!text.contains(/\/Users\/(?!me\b)[a-z]+/), "\(file.lastPathComponent) names a user's folder")
        }
    }

    /// Every address the app can open or ask.
    @Test func onlyKnownHosts() throws {
        let known: Set = ["github.com", "api.github.com", "ko-fi.com", "ffmpeg.org", "brew.sh"]
        for file in files(["swift"]) {
            for match in try String(contentsOf: file, encoding: .utf8).matches(of: /https?:\/\/([A-Za-z0-9.-]+)/) { #expect(known.contains(String(match.1)), "\(file.lastPathComponent): \(match.1)") }
        }
    }
}

struct StringTests {
    private struct Catalog: Decodable {
        struct Unit: Decodable { let value: String }
        struct Form: Decodable { let stringUnit: Unit }
        struct Variations: Decodable { let plural: [String: Form] }
        struct Localization: Decodable {
            let stringUnit: Unit?
            let variations: Variations?
            var values: [String] { stringUnit.map { [$0.value] } ?? variations?.plural.values.map(\.stringUnit.value) ?? [] }
        }
        struct Entry: Decodable { let localizations: [String: Localization] }
        let strings: [String: Entry]
    }

    private func catalog(_ name: String = "Localizable") throws -> [String: Catalog.Entry] {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: root.appending(path: "App/Resources/\(name).xcstrings"))).strings
    }

    @Test(arguments: ["Localizable", "InfoPlist", "ServicesMenu"]) func bothLanguagesAreComplete(_ name: String) throws {
        for (key, entry) in try catalog(name) {
            #expect(Set(entry.localizations.keys) == ["en", "zh-Hans"], "\(key)")
            let formats = entry.localizations.values.flatMap(\.values).map { value in value.matches(of: /%(?:\d\$)?(?:lld|@)/).map { String($0.0) }.sorted() }
            #expect(Set(formats).count == 1, "\(key) has different placeholders")
            #expect(!entry.localizations.values.flatMap(\.values).contains(""), "\(key) is empty")
        }
    }

    /// Keys written out in the code, and keys put together from the names of cases. Nothing is missing and nothing is left over.
    @Test func everyKeyExistsAndIsUsed() throws {
        let known = Set(try catalog().keys)
        var used = Set<String>()
        func add<T: CaseIterable & RawRepresentable>(_ prefix: String, _: T.Type, suffix: String = "") where T.RawValue == String { used.formUnion(T.allCases.map { prefix + $0.rawValue + suffix }) }
        add("settings.", SettingsPage.self); add("filter.", PresetFilter.self); add("status.", JobStatus.self); add("issue.", RecodenCore.Issue.Code.self)
        add("tool.", WorkshopTool.self); add("tool.", WorkshopTool.self, suffix: ".hint"); add("feature.", EngineCapabilities.Feature.self)
        add("display.", RecodenCore.Settings.DisplayMode.self); add("cpu.", RecodenCore.Settings.CPUUsage.self); add("destination.", RecodenCore.Settings.Destination.self); add("mediaKind.", RecodenCore.Settings.MediaKindTag.self); add("theme.", AppAppearance.self)
        add("scaling.", VideoOptions.Scaling.self); add("subtitles.mode.", VideoOptions.Subtitles.self); add("editor.subtitles.", VideoOptions.Subtitles.self); add("rate.", VideoOptions.Rate.self); add("quality.", AudioOptions.Quality.self)
        add("followUp.", CustomGroup.FollowUp.self); add("pdf.filter.", PDFFilterOptions.Filter.self); add("cutter.", CutterOptions.Mode.self); add("cutter.mode.", CutterOptions.Mode.self); add("metadata.", MetadataOptions.Field.self); add("history.filter.", HistoryList.Filter.self)
        for remedy in Set(RecodenCore.Issue.Code.allCases.map { RecodenCore.Issue($0).remedy.rawValue }) { used.formUnion(["remedy.\(remedy)", "remedy.\(remedy).hint"]) }
        used.formUnion(["custom", "managed", "bundled", "homebrew", "system"].map { "engine.source.\($0)" } + ["1", "2", "6"].map { "channels.\($0)" })
        used.formUnion(Preset.builtIn.map { "preset.\($0.id)" } + SettingsPage.sections.map(\.0) + SettingsIndex.rows.flatMap(\.1))

        var written = Set<String>()
        for file in files(["swift"]) where file.path.contains("/RecodenUI/") || file.path.contains("/RecodenEngine/") {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: /\b(?:tr|own|system|SettingsRow|SwitchRow|pathRow)\("([a-zA-Z][\w.]*)"/) { used.insert(String(match.1)) }
            for match in text.matches(of: /caption: (?:[^",\n]*\? )?"([a-zA-Z]+\.[\w.]+)"/) { used.insert(String(match.1)) }
            for match in text.matches(of: /"(note\.\w+)"/) { used.insert(String(match.1)) }
            for match in text.matches(of: /"([a-zA-Z]+\.[\w.]+)"/) { written.insert(String(match.1)) }
        }
        #expect(used.subtracting(known).sorted() == [])
        #expect(known.subtracting(used).subtracting(written).sorted() == [])
    }

    /// A search must be able to lead to every row.
    @Test func searchKnowsEveryRow() throws {
        let indexed = Set(SettingsIndex.rows.flatMap(\.1))
        let text = try String(contentsOf: root.appending(path: "Packages/RecodenKit/Sources/RecodenUI/SettingsPages.swift"), encoding: .utf8)
        let rows = Set(text.matches(of: /\b(?:SettingsRow|SwitchRow|pathRow)\("([\w.]+)"/).map { String($0.1) })
        // Rows that only show information.
        #expect(rows.subtracting(indexed).sorted() == ["about.ffmpeg", "about.privacy", "debug.title", "donate.report", "donate.star", "engine.probe", "updates.brew"])
        #expect(Set(SettingsIndex.rows.map(\.0)) == Set(SettingsPage.allCases))
    }
}
