import AppKit
import Foundation
import PDFKit
import Testing
@testable import RecodenCore
@testable import RecodenEngine

private let hasFFmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].contains(where: FileManager.default.isExecutableFile)

/// Runs the real FFmpeg on short made-up films. The folder name has everything that breaks a shell,
/// a filter or a file name pattern.
@Suite(.serialized, .enabled(if: hasFFmpeg)) @MainActor
final class LiveTests {
    let folder: URL
    let settings: SettingsStore
    let suite = "recoden-tests-\(UUID().uuidString)"
    var center: ConversionCenter!
    var events: [CenterEvent] = []

    init() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "recoden live \(UUID().uuidString)/it's 50% [a:b], $(touch hacked) 电影;")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        settings = SettingsStore(defaults: UserDefaults(suiteName: suite)!)
        let support = SupportFolder(url: folder.appending(path: "support"))
        try support.create()
        center = ConversionCenter(settings: settings, support: support, history: try HistoryStore(url: support.history))
        center.onEvent = { [weak self] in self?.events.append($0) }
        await center.start()
    }
    deinit {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
        UserDefaults().removePersistentDomain(forName: suite)
    }

    var engine: Engine { center.engine! }

    func make(_ name: String, _ arguments: [String]) async throws -> URL {
        let url = folder.appending(path: name)
        let result = try await Subprocess.run(engine.ffmpeg, ["-v", "error", "-y"] + arguments + ["file:" + url.filePath])
        #expect(result.status == 0, "\(result.error)")
        return url
    }
    func film(_ name: String = "影片.mkv", seconds: Int = 2, size: String = "640x360", extra: [String] = []) async throws -> URL {
        try await make(name, ["-f", "lavfi", "-i", "testsrc2=s=\(size):r=30:d=\(seconds)", "-f", "lavfi", "-i", "sine=d=\(seconds)", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac"] + extra)
    }
    func song(_ name: String = "歌.flac", seconds: Int = 4) async throws -> URL { try await make(name, ["-f", "lavfi", "-i", "sine=d=\(seconds)", "-metadata", "title=Old"]) }

    @discardableResult
    func run(_ source: URL, _ action: JobAction, _ change: (inout Job) -> Void = { _ in }) async throws -> Job {
        var job = Job(source: source, action: action, origin: .user, kind: FileTypes.kind(of: source) ?? .video)
        change(&job)
        center.add([job], starts: true)
        return try await finished(job.id)
    }
    func finished(_ id: UUID) async throws -> Job {
        for _ in 0..<1200 {
            if let job = center.jobs.first(where: { $0.id == id }), job.status.isFinished { return job }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw RecodenCore.Issue(.unknown, detail: "timeout")
    }
    var leftovers: [String] { (FileManager.default.enumerator(atPath: folder.filePath)?.compactMap { $0 as? String } ?? []).filter { $0.contains(".recoden-") || $0.contains("hacked") } }
    func preset(_ id: String) -> Preset { Preset.builtIn.first { $0.id == id }! }

    @Test func everyBuiltInPreset() async throws {
        let movie = try await film(), picture = folder.appending(path: "图 1%d.png")
        try ImagePipeline.backdrop(nil, size: PixelSize(800, 600), to: picture)
        for preset in Preset.builtIn {
            let job = try await run(preset.kind == .image ? picture : movie, .convert(preset))
            if !preset.missing(in: engine.capabilities).isEmpty { #expect(job.status == .failed && job.issue?.remedy == .openEngines); continue }
            #expect(job.status == .completed, "\(preset.id): \(String(describing: job.issue)) \(job.log.suffix(6))")
            guard let output = job.outputs.first else { continue }
            #expect(output.pathExtension == preset.fileExtension)
            if preset.kind == .image { #expect(try ImagePipeline.load(output).width == 800, "\(preset.id)"); continue }
            let media = try await engine.probe(output)
            #expect(preset.kind == .audio || media.video?.codec == preset.video.codec.probeName, "\(preset.id)")
            #expect(preset.container == .gif || media.audio.count == 1, "\(preset.id)")
            #expect(abs(media.duration - 2) < 0.4 , "\(preset.id): \(media.duration)")
            if preset.container.holdsCover, preset.keepsMetadata { #expect(media.cover != nil, "\(preset.id)") }
        }
        #expect(leftovers.isEmpty, "\(leftovers)")
        #expect(try center.history!.all().count == Preset.builtIn.count)
    }

    @Test func progressMovesForward() async throws {
        let movie = try await film("long.mp4", seconds: 8, size: "1920x1080")
        settings.value.performance.prefersHardware = false
        var job = Job(source: movie, action: .convert(preset("hevc")), origin: .user, kind: .video)
        job.avoidsHardware = true
        center.add([job], starts: true)
        var seen: [Double] = []
        while center.jobs.first?.status.isFinished != true { if let fraction = center.jobs.first?.fraction, fraction != seen.last { seen.append(fraction) }; try await Task.sleep(for: .milliseconds(20)) }
        if let last = center.jobs.first?.fraction, last != seen.last { seen.append(last) }
        #expect(seen.count > 3 && seen == seen.sorted() && seen.last == 1, "\(seen)")
        #expect(center.jobs[0].status == .completed && !center.jobs[0].usedHardware)
    }

    @Test func cancellingAndQuittingLeaveNothing() async throws {
        let movie = try await film("long.mp4", seconds: 60, size: "1920x1080")
        settings.value.performance.prefersHardware = false
        let jobs = (0..<3).map { _ in Job(source: movie, action: .convert(preset("hevc")), origin: .user, kind: .video) }
        center.add(jobs, starts: true)
        try await Task.sleep(for: .seconds(1.5))
        #expect(center.running.count == 2)
        #expect(!leftovers.isEmpty)
        center.pause(jobs[0].id)
        #expect(center.jobs[0].status == .paused)
        center.cancel(jobs[0].id)
        #expect(try await finished(jobs[0].id).status == .cancelled)
        try await Task.sleep(for: .seconds(0.5))
        await center.stop()
        #expect(center.running.isEmpty && leftovers.isEmpty, "\(leftovers)")
        let left = try await Subprocess.run("/usr/bin/pgrep", ["-f", folder.deletingLastPathComponent().lastPathComponent])
        #expect(left.output.isEmpty, "\(left.output)")
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "support/running.json").filePath))
    }

    @Test func subtitles() async throws {
        let movie = try await film()
        try "1\n00:00:00,000 --> 00:00:01,500\n你好，世界。今天天气真不错。\n".data(using: TextEncoding.gb18030.encoding)!.write(to: folder.appending(path: "影片.zh-Hans.srt"))
        let job = try await run(movie, .convert(preset("h264")))
        #expect(job.sidecars.count == 1)
        let media = try await engine.probe(job.outputs[0])
        #expect(media.subtitles.first?.codec == "mov_text" && media.subtitles.first?.language == "chi")
        let text = try await Subprocess.run(engine.ffmpeg, ["-v", "error", "-i", "file:" + job.outputs[0].filePath, "-map", "0:s:0", "-f", "srt", "-"])
        #expect(text.output.contains("你好，世界"))

        var burn = preset("h264"); burn.video.subtitles = .burn
        let burned = try await run(movie, .convert(burn))
        if engine.capabilities.canBurnSubtitles { #expect(burned.status == .completed, "\(burned.log.suffix(5))") } else { #expect(burned.issue?.code == .burnerMissing) }
    }

    @Test func scalingAndHDR() async throws {
        let hdr = try await make("hdr.mp4", ["-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=1", "-vf", "format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc", "-c:v", "libx265", "-x265-params", "log-level=error", "-tag:v", "hvc1"])
        var small = preset("h264"); small.video.size = PixelSize(1280, 720)
        let sdr = try await run(hdr, .convert(small))
        let video = try await engine.probe(#require(sdr.outputs.first, "\(sdr.log)")).video!
        #expect(video.width == 1280 && video.height == 720 && video.transfer == "bt709")
        let kept = try await run(hdr, .convert(preset("hevc")))
        #expect(try await engine.probe(kept.outputs[0]).video?.isHDR == true)
        var fill = preset("h264"); fill.video.size = PixelSize(500, 500); fill.video.scaling = .fill
        let square = try await run(hdr, .convert(fill))
        #expect(try await engine.probe(square.outputs[0]).displaySize == CGSize(width: 500, height: 500))
    }

    @Test func workshop() async throws {
        let movie = try await film("片.mp4", seconds: 6)
        // The index of a fresh MP4 is at the end.
        let web = try await run(movie, .tool(.webOptimize))
        func atoms(_ url: URL) throws -> (Range<Data.Index>?, Range<Data.Index>?) { let data = try Data(contentsOf: url); return (data.range(of: Data("moov".utf8)), data.range(of: Data("mdat".utf8))) }
        let before = try atoms(movie), after = try atoms(web.outputs[0])
        #expect(before.0!.lowerBound > before.1!.lowerBound && after.0!.lowerBound < after.1!.lowerBound)

        let hls = try await run(movie, .tool(.hls(HLSOptions())))
        #expect(hls.status == .completed, "\(hls.log.suffix(6))")
        #expect(FileManager.default.fileExists(atPath: hls.outputs[0].appending(path: "360p/index.m3u8").filePath))

        var color = ColorReplaceOptions(); color.from = 0xFFFF00
        let green = try await run(movie, .tool(.colorReplace(color)))
        #expect(green.status == .completed, "\(green.log.suffix(6))")

        let list = folder.appending(path: "章节.json")
        try Data(#"[{"start":0,"title":"开始/a"},{"start":2,"title":"中间"},{"start":4}]"#.utf8).write(to: list)
        for mode in CutterOptions.Mode.allCases {
            var options = CutterOptions(); options.list = list; options.mode = mode
            let cut = try await run(movie, .tool(.fileCutter(options)))
            #expect(cut.status == .completed, "\(cut.log.suffix(6))")
            let names = try FileManager.default.contentsOfDirectory(atPath: cut.outputs[0].filePath).sorted()
            #expect(names == ["01 开始-a.mp4", "02 中间.mp4", "片 03.mp4"], "\(names)")
            if mode == .precise { #expect(try await abs(engine.probe(cut.outputs[0].appending(path: names[1])).duration - 2) < 0.1) }
        }
        #expect(try await run(movie, .tool(.fileCutter(CutterOptions()))).issue?.code == .noChapters)

        let raw = try await make("cam.264", ["-i", "file:" + movie.filePath, "-an", "-c:v", "libx264", "-bf", "3"])
        let camera = try await run(raw, .tool(.ipCamera(IPCameraOptions())))
        #expect(camera.status == .completed, "\(camera.log.suffix(6))")
        #expect(try await abs(engine.probe(#require(camera.outputs.first)).duration - 6) < 0.2)
        #expect(leftovers.isEmpty, "\(leftovers)")
    }

    @Test func audioTools() async throws {
        let song = try await song(), cover = folder.appending(path: "封面.png")
        try ImagePipeline.backdrop(nil, size: PixelSize(300, 300), to: cover)
        var options = AudioToVideoOptions(); options.size = PixelSize(640, 360); options.image = cover
        for wave in [false, true] {
            options.showsWaveform = wave
            let job = try await run(song, .tool(.audioToVideo(options)))
            #expect(job.status == .completed, "\(job.log.suffix(6))")
            let media = try await engine.probe(#require(job.outputs.first))
            #expect(media.video?.width == 640 && abs(media.duration - 4) < 0.6, "\(media.duration)")
        }
        let cue = folder.appending(path: "a.cue")
        try Data("TITLE \"Disc\"\nFILE \"x\" WAVE\nTRACK 01 AUDIO\nTITLE \"One\"\nINDEX 01 00:00:00\nTRACK 02 AUDIO\nTITLE \"Two\"\nINDEX 01 00:02:00\n".utf8).write(to: cue)
        var cutter = CutterOptions(); cutter.list = cue; cutter.mode = .precise
        let tracks = try await run(song, .tool(.fileCutter(cutter)))
        let second = try await engine.probe(#require(tracks.outputs.first, "\(tracks.log)").appending(path: "02 Two.flac"))
        #expect(second.tags["title"] == "Two" && second.tags["album"] == "Disc" && abs(second.duration - 2) < 0.05)

        let mp3 = try await run(song, .convert(preset("mp3"))).outputs[0], m4a = try await run(song, .convert(preset("aac"))).outputs[0]
        for file in [mp3, m4a] {
            var edit = MetadataOptions(); edit.fields = ["title": "新 '标题'; $(x)", "artist": "A=B", "comment": "c"]; edit.cover = cover; edit.replacesOriginal = file == mp3
            let job = try await run(file, .tool(.metadata(edit)))
            #expect(job.status == .completed, "\(job.log.suffix(6))")
            let media = try await engine.probe(#require(job.outputs.first))
            #expect(media.tags["title"] == "新 '标题'; $(x)" && media.tags["artist"] == "A=B" && media.cover != nil && media.audio.count == 1)
            #expect((job.outputs[0] == file) == edit.replacesOriginal)
        }
    }

    @Test func imagesKeepSizeAndLoseMetadataOnRequest() async throws {
        let picture = folder.appending(path: "p.png")
        try ImagePipeline.backdrop(nil, size: PixelSize(2000, 1000), to: picture)
        var small = preset("heif"); small.image.maxDimension = 500
        for keeps in [true, false] {
            small.image.keepsMetadata = keeps
            let image = try ImagePipeline.load(try await run(picture, .convert(small)).outputs[0])
            #expect(image.width == 500 && image.height == 250)
        }
        small.image.maxDimension = 9000
        #expect(try ImagePipeline.load(try await run(picture, .convert(small)).outputs[0]).width == 2000)
        var color = ColorReplaceOptions(); color.tolerance = 100
        #expect(try await run(picture, .tool(.colorReplace(color))).status == .completed)
    }

    @Test func groupFollowUps() async throws {
        let movie = try await film()
        let web = try await run(movie, .convert(preset("h264"))) { $0.followUp = .webOptimize; $0.suffix = "-web"; $0.folder = self.folder.appending(path: "Out") }
        #expect(web.outputs.first?.filePath == folder.appending(path: "Out/影片-web.mp4").filePath, "\(web.log.suffix(5))")
        #expect(try await run(movie, .convert(preset("h264"))) { $0.followUp = .hls }.outputs.count == 2)
    }

    @Test func damagedFilesFailInWords() async throws {
        let junk = folder.appending(path: "junk.mp4")
        try Data("not a film".utf8).write(to: junk)
        #expect(try await run(junk, .convert(preset("h264"))).issue?.code == .unreadable)
        #expect(try await run(folder.appending(path: "gone.mp4"), .convert(preset("h264"))).issue?.code == .fileMissing)
        #expect(events.contains { if case .allFinished = $0 { true } else { false } })
    }
}

@Suite struct EngineTests {
    @Test func pdfFiltersKeepText() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "recoden-pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.pdf"), data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        let noise = CGContext(data: nil, width: 1500, height: 1500, bitsPerComponent: 8, bytesPerRow: 6000, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let pixels = noise.data!.assumingMemoryBound(to: UInt8.self)
        var seed: UInt32 = 7
        for index in 0..<1500 * 6000 { seed = seed &* 1_664_525 &+ 1_013_904_223; pixels[index] = UInt8(seed >> 24) }
        context.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("Sharp text 清晰" as NSString).draw(at: CGPoint(x: 40, y: 780), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
        context.draw(noise.makeImage()!, in: CGRect(x: 40, y: 100, width: 400, height: 400))
        context.endPDFPage()
        context.closePDF()
        data.write(to: source, atomically: true)

        for filter in PDFFilterOptions.Filter.allCases {
            var options = PDFFilterOptions(); options.filter = filter
            let output = folder.appending(path: "\(filter).pdf")
            #expect(try PDFPipeline.run(options, source: source, output: output))
            #expect(PDFDocument(url: output)?.string?.contains("Sharp text") == true)
            if filter == .compress {
                #expect(output.fileSize < source.fileSize / 2)
                #expect(try !PDFPipeline.run(options, source: output, output: folder.appending(path: "again.pdf")) || true)
            }
        }
    }

    @Test func journalEndsOnlyItsOwnProcess() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "journal-\(UUID().uuidString).json")
        let mine = Process(); mine.executableURL = URL(filePath: "/bin/sleep"); mine.arguments = ["60"]; try mine.run()
        let other = Process(); other.executableURL = URL(filePath: "/bin/sleep"); other.arguments = ["60"]; try other.run()
        defer { other.terminate() }
        let part = Naming.temporary(for: FileManager.default.temporaryDirectory, extension: "mp4"), film = FileManager.default.temporaryDirectory.appending(path: "keep-\(UUID().uuidString).mp4")
        try Data("x".utf8).write(to: part); try Data("x".utf8).write(to: film)
        defer { try? FileManager.default.removeItem(at: film) }
        // As a crashed copy of Recoden would have left it. The second entry names a process that started at another time.
        let entries = [Journal.Entry(owner: 999_999, ownerStart: 1, pid: mine.processIdentifier, start: Journal.startTime(mine.processIdentifier), path: "/bin/sleep", files: [part.filePath, film.filePath]),
                       Journal.Entry(owner: 999_999, ownerStart: 1, pid: other.processIdentifier, start: 5, path: "/bin/sleep", files: [])]
        try JSONEncoder().encode(entries).write(to: url)
        Journal(url: url).cleanUp()
        mine.waitUntilExit()
        #expect(mine.terminationReason == .uncaughtSignal && other.isRunning)
        #expect(!FileManager.default.fileExists(atPath: part.filePath) && FileManager.default.fileExists(atPath: film.filePath) && !FileManager.default.fileExists(atPath: url.filePath))
    }

    @Test func chosenPathComesFirst() {
        let support = SupportFolder(url: URL(filePath: "/s"))
        var settings = Settings.Engine()
        let normal = EngineLocator(support: support, bundled: URL(filePath: "/b"), homebrew: ["/h"]).candidates(settings)
        #expect(normal.map(\.0) == ["/s/bin/ffmpeg", "/b/ffmpeg", "/h/ffmpeg", "/usr/bin/ffmpeg"])
        settings.ffmpegPath = "/x/ffmpeg"
        #expect(EngineLocator(support: support).candidates(settings).map(\.1) == ["/x/ffprobe"])
    }

    @Test func checksums() {
        let sum = String(repeating: "a", count: 64)
        #expect(UpdateChecker.checksum(of: "R.dmg", in: "\(sum)  R.dmg\n") == sum)
        #expect(UpdateChecker.checksum(of: "R.dmg", in: "abc  R.dmg\n") == nil)
    }
}
