import Foundation
import Testing
@testable import RecodenCore

func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "recoden-test-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct StorageTests {
    @Test func names() throws {
        #expect(Naming.clean("a/b:c") == "a-b-c")
        #expect(Naming.clean("..") == "Untitled")
        #expect(Naming.clean(String(repeating: "影", count: 200)).utf8.count <= 200)
        #expect(Naming.baseName(source: URL(filePath: "/x/film.mkv"), presetName: "HEVC") == "film (HEVC)")
        #expect(Naming.relativeFolder(of: URL(filePath: "/a/b/c/d.mp4"), in: URL(filePath: "/a")) == "b/c")
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for text in ["1", "2"] {
            let part = Naming.temporary(for: folder, extension: "mp4")
            try Data(text.utf8).write(to: part)
            let done = try Naming.publish(part, as: "film", extension: "mp4", in: folder)
            #expect(done.lastPathComponent == (text == "1" ? "film.mp4" : "film 2.mp4"))
        }
        #expect(try String(contentsOf: folder.appending(path: "film.mp4"), encoding: .utf8) == "1")
    }

    @Test func settingsSurviveOtherVersions() {
        let settings = Settings(stored: Data(#"{"general":{"displayMode":"list","unknown":1},"performance":{"cpu":"warp"},"finished":{"quits":true}}"#.utf8))
        #expect(settings.general.displayMode == .list && settings.performance.cpu == .medium && settings.finished.quits)
        #expect(Settings(stored: Data("nonsense".utf8)) == Settings())
        #expect(!Settings().advanced.trashesOriginal && Settings().advanced.startsExternal && !Settings().updates.checks)
    }

    @Test func libraryKeepsBuiltInsAndDropsDamage() throws {
        var library = Library()
        library.presets.removeAll { $0.id == "av1" }
        library.presets[0].video.quality = 90
        let data = try JSONEncoder().encode(library)
        let read = Library(data: data)
        #expect(read.preset("av1") != nil && read.preset("h264")?.video.quality == 90 && Set(read.presets.map(\.id)).count == Preset.builtIn.count)
        #expect(Library(data: Data(#"{"presets":[{"id":1}]}"#.utf8)).presets.count == Preset.builtIn.count)
        let copies = try Library.imported(from: Library.export([library.presets[0]]))
        #expect(copies.count == 1 && !copies[0].isBuiltIn && copies[0].video.quality == 90)
        #expect(throws: Library.ImportFailure.self) { try Library.imported(from: Data("{}".utf8)) }
    }

    @Test func builtInsAreConsistent() {
        for preset in Preset.builtIn { #expect(preset.normalized == preset, "\(preset.id)") }
        #expect(Set(Preset.builtIn.map(\.id)).count == Preset.builtIn.count)
    }

    @Test func history() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try HistoryStore(url: folder.appending(path: "h.sqlite"))
        for day in 0..<5 { try store.add(HistoryEntry(date: Date(timeIntervalSince1970: Double(day) * 86400), source: URL(filePath: "/a'\(day).mkv"), outputs: [], action: .tool(.webOptimize), status: .completed, sourceBytes: 100, outputBytes: 40, duration: 1)) }
        #expect(try store.all().map(\.source.lastPathComponent) == ["a'4.mkv", "a'3.mkv", "a'2.mkv", "a'1.mkv", "a'0.mkv"])
        #expect(try abs(store.all()[0].savings! - 0.6) < 0.001)
        var limits = Settings.History(); limits.maxItems = 3; limits.maxDays = 0
        try store.trim(limits)
        #expect(try store.all().count == 3)
        limits.maxDays = 1
        try store.trim(limits, now: Date(timeIntervalSince1970: 4.5 * 86400))
        #expect(try store.all().count == 1)
        try store.clear()
        #expect(try store.all().isEmpty)
    }

    @Test func colorTable() {
        var options = ColorReplaceOptions(); options.from = 0x00FF00; options.to = 0x0000FF
        let table = ColorTable(options, size: 2).data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(table.count == 32)
        #expect(Array(table[8..<12]) == [0, 0, 1, 1])   // green became blue
        #expect(Array(table[4..<8]) == [1, 0, 0, 1])    // the opposite corner stayed
    }
}
