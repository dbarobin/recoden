import Foundation
import Testing
@testable import RecodenCore

func engine(_ encoders: Set<String> = ["h264_videotoolbox", "hevc_videotoolbox", "libx264", "libx265", "aac", "aac_at", "libmp3lame", "flac", "alac", "libopus", "libvpx-vp9", "ac3", "mpeg2video", "gif", "pcm_s16le"], filters: Set<String> = ["scale"]) -> EngineCapabilities {
    var engine = EngineCapabilities()
    engine.encoders = encoders
    engine.filters = filters
    engine.scalerConvertsHDR = true
    return engine
}
func film(width: Int = 1920, height: Int = 1080, audio: String = "aac", hdr: Bool = false) -> MediaInfo {
    var media = MediaInfo()
    var video = MediaInfo.Stream(); video.index = 0; video.kind = .video; video.codec = "h264"; video.width = width; video.height = height; video.fps = 30
    if hdr { video.transfer = "smpte2084"; video.pixelFormat = "yuv420p10le" }
    var sound = MediaInfo.Stream(); sound.index = 1; sound.kind = .audio; sound.codec = audio; sound.channels = 2; sound.sampleRate = 48000
    media.streams = [video, sound]
    media.duration = 60
    media.bitRate = 8_000_000
    return media
}
let source = URL(filePath: "/tmp/it's $(touch x) 电影;.mkv"), output = URL(filePath: "/tmp/out.mp4")
func preset(_ id: String) -> Preset { Preset.builtIn.first { $0.id == id }! }
extension Array where Element == String {
    func value(after flag: String) -> String? { firstIndex(of: flag).flatMap { indices.contains($0 + 1) ? self[$0 + 1] : nil } }
}

@Suite struct CommandTests {
    @Test func pathsStayOneArgument() throws {
        let step = try CommandBuilder(EncodeContext(engine: engine())).plan(preset("h264"), media: film(), source: source, output: output).steps[0]
        #expect(step.arguments.contains("file:/tmp/it's $(touch x) 电影;.mkv"))
        #expect(step.arguments.value(after: "-progress") == "pipe:1")
        #expect(step.arguments.last == "file:/tmp/out.mp4")
    }

    @Test func hardwareFallsBackToSoftware() throws {
        var context = EncodeContext(engine: engine())
        #expect(try CommandBuilder(context).plan(preset("hevc"), media: film(), source: source, output: output).encoder == "hevc_videotoolbox")
        context.prefersHardware = false
        #expect(try CommandBuilder(context).plan(preset("hevc"), media: film(), source: source, output: output).encoder == "libx265")
        context = EncodeContext(engine: engine(["libx265", "aac"]))
        #expect(try CommandBuilder(context).plan(preset("hevc"), media: film(), source: source, output: output).encoder == "libx265")
    }

    @Test func missingEncoderIsReportedBeforeRunning() {
        #expect(preset("av1").missing(in: engine()) == [.videoEncoder(.av1)])
        #expect(preset("webp").missing(in: engine()) == [.webP])
        #expect(preset("h264").missing(in: nil) == [.engine])
        #expect(preset("heif").missing(in: nil).isEmpty)
        var burn = preset("h264"); burn.video.subtitles = .burn
        #expect(burn.missing(in: engine()) == [.subtitleBurner])
        #expect(burn.missing(in: engine(), hasSubtitles: false).isEmpty)
    }

    @Test func compatibleAudioIsCopied() throws {
        let builder = CommandBuilder(EncodeContext(engine: engine()))
        #expect(try builder.plan(preset("h264"), media: film(), source: source, output: output).steps[0].arguments.value(after: "-c:a:0") == "copy")
        #expect(try builder.plan(preset("h264"), media: film(audio: "vorbis"), source: source, output: output).steps[0].arguments.value(after: "-c:a:0") == "aac_at")
        var context = EncodeContext(engine: engine()); context.encodesAllAudio = true
        #expect(try CommandBuilder(context).plan(preset("h264"), media: film(), source: source, output: output).steps[0].arguments.value(after: "-c:a:0") == "aac_at")
    }

    @Test func intelUsesABitRate() throws {
        var context = EncodeContext(engine: engine()); context.isAppleSilicon = false
        let arguments = try CommandBuilder(context).plan(preset("h264"), media: film(), source: source, output: output).steps[0].arguments
        #expect(!arguments.contains("-q:v") && arguments.contains("-b:v"))
    }

    @Test func h264ConvertsHDR() throws {
        let builder = CommandBuilder(EncodeContext(engine: engine()))
        #expect(try builder.plan(preset("h264"), media: film(hdr: true), source: source, output: output).steps[0].arguments.value(after: "-vf")?.contains("out_transfer=bt709") == true)
        let hevc = try builder.plan(preset("hevc"), media: film(hdr: true), source: source, output: output).steps[0].arguments
        #expect(hevc.value(after: "-pix_fmt") == "p010le" && !hevc.contains("-vf"))
    }

    @Test func fitsWithoutEnlarging() {
        #expect(CommandBuilder.fitted(CGSize(width: 3840, height: 2160), into: PixelSize(1920, 1080)) == PixelSize(1920, 1080))
        #expect(CommandBuilder.fitted(CGSize(width: 640, height: 360), into: PixelSize(1920, 1080)) == PixelSize(640, 360))
        #expect(CommandBuilder.fitted(CGSize(width: 2160, height: 3840), into: PixelSize(1920, 1080)) == PixelSize(1080, 1920))
    }

    @Test func gifTakesTwoRuns() throws {
        let plan = try CommandBuilder(EncodeContext(engine: engine())).plan(preset("gif"), media: film(), source: source, output: output)
        #expect(plan.steps.count == 2)
        #expect(abs(plan.steps.reduce(0) { $0 + $1.weight } - 1) < 0.001)
    }

    @Test func burningNamesOnlyAFileInTheWorkFolder() throws {
        var context = EncodeContext(engine: engine(filters: ["subtitles"]))
        context.subtitles = [PreparedSubtitle(file: URL(filePath: "/tmp/work/0.srt"), language: "chi")]
        var burn = preset("h264"); burn.video.subtitles = .burn
        let plan = try CommandBuilder(context).plan(burn, media: film(), source: source, output: output)
        #expect(plan.steps.count == 2)
        #expect(plan.steps[1].arguments.value(after: "-vf") == "subtitles=filename=burn.ass")
    }

    @Test func subtitlesGoIntoTheContainer() throws {
        var context = EncodeContext(engine: engine())
        context.subtitles = [PreparedSubtitle(file: URL(filePath: "/tmp/work/0.srt"), language: "chi")]
        let arguments = try CommandBuilder(context).plan(preset("h264"), media: film(), source: source, output: output).steps[0].arguments
        #expect(arguments.value(after: "-c:s:0") == "mov_text" && arguments.contains("language=chi"))
        context.ignoresSubtitles = true
        #expect(try !CommandBuilder(context).plan(preset("h264"), media: film(), source: source, output: output).steps[0].arguments.contains("-c:s:0"))
    }

    @Test func hlsDoesNotEnlarge() throws {
        var options = HLSOptions(); options.heights = [1080, 720, 480]
        #expect(options.rungs(sourceHeight: 720) == [720, 480])
        #expect(options.rungs(sourceHeight: 240) == [240])
        let plan = try CommandBuilder(EncodeContext(engine: engine())).hls(options, media: film(), source: source)
        #expect(plan.steps[0].arguments.value(after: "-var_stream_map") == "v:0,a:0,name:1080p v:1,a:1,name:720p v:2,a:2,name:480p")
    }

    @Test func readsFrameRateFromHeaders() {
        let log = "x num_units_in_tick 0001 = 1\nx time_scale 00111100 = 60"
        #expect(CommandBuilder.frameRate(inTrace: log, isHEVC: false) == 30)
        #expect(CommandBuilder.frameRate(inTrace: log, isHEVC: true) == 60)
        #expect(CommandBuilder.frameRate(inTrace: "", isHEVC: false) == nil)
    }
}
