import Foundation

/// One run of FFmpeg. `arguments` go to the process as they are, never through a shell.
public struct CommandStep: Hashable, Sendable {
    public var arguments: [String]
    /// The share of the whole job this run takes.
    public var weight: Double
    /// Seconds of output, to turn the reported time into a fraction. 0: unknown.
    public var duration: Double
    public init(_ arguments: [String], weight: Double = 1, duration: Double = 0) { self.arguments = arguments; self.weight = weight; self.duration = duration }
}

public struct CommandPlan: Hashable, Sendable {
    public var steps: [CommandStep]
    public var encoder: String?
    public var usesHardware: Bool { encoder?.hasSuffix("_videotoolbox") ?? false }
    public init(steps: [CommandStep], encoder: String? = nil) { self.steps = steps; self.encoder = encoder }
}

/// Subtitles that were already converted to UTF-8 in the work folder.
public struct PreparedSubtitle: Hashable, Sendable {
    public var file: URL
    public var language: String?
    public init(file: URL, language: String?) { self.file = file; self.language = language }
}

/// Everything the arguments depend on besides the preset.
public struct EncodeContext: Sendable {
    public var engine: EngineCapabilities
    public var prefersHardware = true
    /// Constant quality in VideoToolbox needs Apple silicon.
    public var isAppleSilicon = true
    public var threads: Int?
    public var dvd = Settings.DVDStandard.ntsc
    public var subtitles: [PreparedSubtitle] = []
    public var makesCover = true
    /// Written into MP4 files for the Apple apps.
    public var mediaType: Int?
    public var genre = ""
    // Remedies the user, or an automatic second try, has chosen.
    public var encodesAllAudio = false
    public var ignoresSubtitles = false
    public init(engine: EngineCapabilities) { self.engine = engine }
}

/// Builds FFmpeg arguments from presets. It uses only encoders and filters the installed FFmpeg listed.
///
/// Programs run in the work folder, so filters and playlists can name files there without a path
/// that would need escaping.
public struct CommandBuilder: Sendable {
    public var context: EncodeContext
    public init(_ context: EncodeContext) { self.context = context }

    static let start = ["-hide_banner", "-nostats", "-loglevel", "warning", "-progress", "pipe:1", "-y"]
    public static let burnFile = "burn.ass", paletteFile = "palette.png", coverFile = "cover.jpg"

    /// `file:` keeps a colon or a leading dash in a name from being read as a protocol or an option.
    static func file(_ url: URL) -> String { "file:" + url.filePath }

    public func plan(_ preset: Preset, media: MediaInfo, source: URL, output: URL) throws -> CommandPlan {
        let preset = preset.normalized
        if let missing = preset.missing(in: context.engine, media: media, hasSubtitles: burnSource(preset, media) != nil).first { throw Issue(missing) }
        switch preset.kind {
        case .image: throw Issue(.unsupportedImage)
        case .audio: return try audioPlan(preset, media, source, output)
        case .video:
            guard media.video != nil else { throw Issue(.noVideo) }
            return preset.container == .gif ? gifPlan(preset, media, source, output) : videoPlan(preset, media, source, output)
        }
    }

    // MARK: Video

    private enum BurnSource { case sidecar(PreparedSubtitle), track(Int) }
    private func burnSource(_ preset: Preset, _ media: MediaInfo) -> BurnSource? {
        guard preset.kind == .video, preset.video.subtitles == .burn, !context.ignoresSubtitles else { return nil }
        if let first = context.subtitles.first { return .sidecar(first) }
        return media.subtitles.first(where: \.isTextSubtitle).map { .track($0.index) }
    }

    private func videoPlan(_ preset: Preset, _ media: MediaInfo, _ source: URL, _ output: URL) -> CommandPlan {
        let stream = media.video!, options = preset.video
        let encoder = context.engine.encoder(for: options.codec, preferHardware: context.prefersHardware && options.allowsHardware)
        var steps: [CommandStep] = [], filters: [String] = []

        switch burnSource(preset, media) {
        case .sidecar(let subtitle): steps.append(CommandStep(Self.start + ["-i", Self.file(subtitle.file), Self.burnFile], weight: 0.02))
        case .track(let index): steps.append(CommandStep(Self.start + ["-i", Self.file(source), "-map", "0:\(index)", Self.burnFile], weight: 0.02))
        case nil: break
        }

        var arguments = Self.start
        if options.codec != .copy, context.prefersHardware, context.engine.accelerators.contains("videotoolbox"), ["h264", "hevc", "prores", "vp9", "av1"].contains(stream.codec) { arguments += ["-hwaccel", "videotoolbox"] }
        arguments += ["-i", Self.file(source)]
        let tracks = subtitleTracks(preset, media)
        for track in tracks { if case .sidecar(let subtitle) = track { arguments += ["-i", Self.file(subtitle.file)] } }

        arguments += ["-map", "0:\(stream.index)"]
        arguments += audioArguments(preset, media)

        var input = 1
        for (position, track) in tracks.enumerated() {
            switch track {
            case .sidecar(let subtitle):
                arguments += ["-map", "\(input):0", "-c:s:\(position)", preset.container == .mkv && ["ass", "ssa"].contains(subtitle.file.pathExtension.lowercased()) ? "copy" : preset.container.subtitleCodec!]
                if let language = subtitle.language { arguments += ["-metadata:s:s:\(position)", "language=\(language)"] }
                input += 1
            case .track(let stream):
                let copies = preset.container == .mkv && stream.codec != "mov_text" || preset.container.subtitleCodec == stream.codec
                arguments += ["-map", "0:\(stream.index)", "-c:s:\(position)", copies ? "copy" : preset.container.subtitleCodec!]
            }
        }

        if options.codec == .copy {
            arguments += ["-c:v", "copy"]
            if stream.codec == "hevc", preset.container.isMP4Family { arguments += ["-tag:v", "hvc1"] }
        } else {
            if preset.toneMaps(media) { filters.append(toneMapper) }
            filters += preset.container == .dvd ? dvdFilters(media) : scaleFilters(options, media)
            if let fps = options.fps, preset.container != .dvd { filters.append("fps=\(Self.number(fps))") }
            if steps.isEmpty == false { filters.append("subtitles=filename=\(Self.burnFile)") }
            if !filters.isEmpty { arguments += ["-vf", filters.joined(separator: ",")] }
            arguments += videoArguments(preset, media, encoder: encoder ?? "")
        }
        if let threads = context.threads { arguments += ["-threads", "\(threads)"] }
        arguments += metadataArguments(preset) + trailer(preset, media, output)
        steps.append(CommandStep(arguments, duration: length(preset, media)))
        return CommandPlan(steps: steps, encoder: options.codec == .copy ? nil : encoder)
    }

    private func videoArguments(_ preset: Preset, _ media: MediaInfo, encoder: String) -> [String] {
        let options = preset.video, tenBit = media.video!.isTenBit && !preset.toneMaps(media)
        var result = ["-c:v", encoder]
        let quality = Double(options.quality), usesRate = options.rate == .bitRate
        let rate = ["-b:v", "\(options.kilobits)k"], capped = rate + ["-maxrate", "\(options.kilobits * 3 / 2)k", "-bufsize", "\(options.kilobits * 2)k"]
        func crf(_ highest: Double, _ slope: Double) -> [String] { ["-crf", "\(Int((highest - quality * slope).rounded()))"] }

        switch encoder {
        case "h264_videotoolbox", "hevc_videotoolbox":
            result += ["-allow_sw", "1"]
            if usesRate { result += rate }
            else if context.isAppleSilicon { result += ["-q:v", "\(min(100, max(1, Int((15 + quality * 0.7).rounded()))))"] }
            else { result += ["-b:v", "\(max(200, Int(Self.expectedKilobits(options, media))))k"] }
            result += options.codec == .hevc && tenBit ? ["-profile:v", "main10", "-pix_fmt", "p010le"] : ["-pix_fmt", options.codec == .hevc ? "nv12" : "yuv420p"]
        case "libx264": result += ["-preset", "medium"] + (usesRate ? capped : crf(40, 0.3)) + ["-pix_fmt", "yuv420p"]
        case "libx265": result += ["-preset", "medium", "-x265-params", "log-level=error"] + (usesRate ? capped : crf(43, 0.3)) + ["-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p"]
        case "libsvtav1": result += ["-preset", "8"] + (usesRate ? rate : crf(58, 0.45)) + ["-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p"]
        case "libaom-av1": result += ["-cpu-used", "6", "-row-mt", "1"] + (usesRate ? rate : crf(58, 0.45) + ["-b:v", "0"]) + ["-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p"]
        case "librav1e": result += ["-speed", "8"] + (usesRate ? rate : ["-qp", "\(Int(200 - quality * 1.6))"]) + ["-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p"]
        case "libvpx-vp9": result += ["-deadline", "good", "-cpu-used", "3", "-row-mt", "1"] + (usesRate ? rate : crf(55, 0.4) + ["-b:v", "0"]) + ["-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p"]
        case "prores_videotoolbox": result += ["-profile:v", "hq", "-pix_fmt", "p210le"]
        case "prores_ks": result += ["-profile:v", "3", "-vendor", "apl0", "-pix_fmt", "yuv422p10le"]
        case "prores": result += ["-profile:v", "3", "-pix_fmt", "yuv422p10le"]
        case "mpeg2video": result += ["-b:v", "\(min(max(options.kilobits, 1500), 8000))k", "-maxrate", "9000k", "-bufsize", "1835k", "-pix_fmt", "yuv420p"]
        default: break
        }
        if options.codec == .hevc, preset.container.isMP4Family { result += ["-tag:v", "hvc1"] }
        return result
    }

    var toneMapper: String {
        if context.engine.filters.contains("zscale"), context.engine.filters.contains("tonemap") {
            return "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
        }
        return "scale=out_primaries=bt709:out_transfer=bt709:out_color_matrix=bt709:out_range=tv:intent=perceptual,format=yuv420p"
    }

    /// Fits a picture into a box without enlarging it. The box turns with an upright picture.
    public static func fitted(_ size: CGSize, into box: PixelSize) -> PixelSize {
        let upright = size.height > size.width && box.width > box.height
        let (width, height) = upright ? (Double(box.height), Double(box.width)) : (Double(box.width), Double(box.height))
        let factor = min(1, width / size.width, height / size.height)
        func even(_ value: Double) -> Int { max(2, Int((value * factor / 2).rounded()) * 2) }
        return PixelSize(even(size.width), even(size.height))
    }

    private func scaleFilters(_ options: VideoOptions, _ media: MediaInfo) -> [String] {
        guard let shown = media.displaySize, let width = media.video?.width, let height = media.video?.height else { return [] }
        guard let box = options.size else { return width % 2 == 0 && height % 2 == 0 ? [] : ["crop=trunc(iw/2)*2:trunc(ih/2)*2"] }
        switch options.scaling {
        case .fit:
            let size = Self.fitted(shown, into: box)
            return ["scale=\(size.width):\(size.height):flags=lanczos", "setsar=1"]
        case .fill:
            let factor = max(Double(box.width) / shown.width, Double(box.height) / shown.height)
            let size = PixelSize(max(box.width, Int((shown.width * factor / 2).rounded(.up)) * 2), max(box.height, Int((shown.height * factor / 2).rounded(.up)) * 2))
            return ["scale=\(size.width):\(size.height):flags=lanczos", "crop=\(box.width):\(box.height)", "setsar=1"]
        case .stretch: return ["scale=\(box.width):\(box.height):flags=lanczos", "setsar=1"]
        }
    }

    /// DVD pixels are not square: the picture is fitted into a 16:9 or 4:3 frame of fixed size.
    private func dvdFilters(_ media: MediaInfo) -> [String] {
        let frame = context.dvd == .ntsc ? PixelSize(720, 480) : PixelSize(720, 576)
        let shape = media.displaySize.map { $0.width / $0.height } ?? 16.0 / 9
        let wide = shape > 1.5, target = wide ? 16.0 / 9 : 4.0 / 3
        func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }
        let width = even(Double(frame.width) * min(1, shape / target)), height = even(Double(frame.height) * min(1, target / shape))
        return ["scale=\(width):\(height):flags=lanczos", "pad=\(frame.width):\(frame.height):(ow-iw)/2:(oh-ih)/2", "setdar=\(wide ? "16/9" : "4/3")", "fps=\(context.dvd == .ntsc ? "30000/1001" : "25")"]
    }

    /// Two runs. Doing it in one would keep every frame in memory until the palette is ready.
    /// A few frames a second are enough to choose the colors.
    private func gifPlan(_ preset: Preset, _ media: MediaInfo, _ source: URL, _ output: URL) -> CommandPlan {
        let fps = min(preset.video.fps ?? 15, media.video?.fps ?? 15, 50)
        let shape = (preset.toneMaps(media) ? [toneMapper] : []) + scaleFilters(preset.video, media)
        func chain(_ fps: Double) -> String { (["fps=\(Self.number(fps))"] + shape).joined(separator: ",") }
        let input = ["-i", Self.file(source)], stream = "0:\(media.video!.index)", duration = length(preset, media)
        let limit = preset.maxDuration.map { ["-t", Self.number($0)] } ?? []
        return CommandPlan(steps: [
            CommandStep(Self.start + input + limit + ["-map", stream, "-vf", chain(min(fps, 4)) + ",palettegen=stats_mode=full", "-frames:v", "1", "-update", "1", Self.paletteFile], weight: 0.15),
            CommandStep(Self.start + input + ["-i", Self.paletteFile, "-filter_complex", "[\(stream)]\(chain(fps))[v];[v][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle[out]", "-map", "[out]"] + limit + ["-loop", "0", "-f", "gif", Self.file(output)], weight: 0.85, duration: duration),
        ], encoder: "gif")
    }

    // MARK: Subtitles

    private enum SubtitleTrack { case sidecar(PreparedSubtitle), track(MediaInfo.Stream) }
    private func subtitleTracks(_ preset: Preset, _ media: MediaInfo) -> [SubtitleTrack] {
        guard preset.container.subtitleCodec != nil, !context.ignoresSubtitles else { return [] }
        let own = media.subtitles.filter { $0.isTextSubtitle || preset.container == .mkv && !$0.codec.isEmpty }.map(SubtitleTrack.track)
        return switch preset.video.subtitles {
        case .embed: context.subtitles.map(SubtitleTrack.sidecar) + own
        case .copy: own
        case .burn, .ignore: []
        }
    }

    // MARK: Audio

    private func audioArguments(_ preset: Preset, _ media: MediaInfo) -> [String] {
        guard preset.audio.codec != .none else { return ["-an"] }
        let tracks = [.mp4, .mov, .mkv].contains(preset.container) ? media.audio : Array(media.audio.prefix(1))
        var result: [String] = []
        for (position, stream) in tracks.enumerated() {
            result += ["-map", "0:\(stream.index)"]
            result += codecArguments(preset, stream, position)
        }
        return result
    }

    private func codecArguments(_ preset: Preset, _ stream: MediaInfo.Stream, _ position: Int) -> [String] {
        let options = preset.audio
        let isPlain = options.sampleRate == nil && options.channels == nil && preset.maxDuration == nil
        if options.copiesCompatible, !context.encodesAllAudio, isPlain, preset.container.copyableAudio.contains(stream.codec) { return ["-c:a:\(position)", "copy"] }
        let channels = options.channels ?? stream.channels ?? 2
        var encoder = context.engine.encoder(for: options.codec) ?? ""
        // Apple's encoder is picky about surround layouts.
        if encoder == "aac_at", channels > 2, context.engine.has("aac") { encoder = "aac" }
        if encoder == "pcm_s16le", context.engine.has("pcm_s24le"), stream.codec.contains("24") || stream.codec.contains("32") || stream.codec.contains("f32") { encoder = "pcm_s24le" }
        var result = ["-c:a:\(position)", encoder]
        if !options.codec.isLossless { result += ["-b:a:\(position)", "\(options.effectiveKilobits * (channels > 2 && options.codec == .aac ? 2 : 1))k"] }
        if options.codec == .opus { if channels > 2 { result += ["-filter:a:\(position)", "aformat=channel_layouts=7.1|5.1|stereo"] } }
        else if let rate = options.sampleRate { result += ["-ar:a:\(position)", "\(options.codec == .aac || options.codec == .mp3 || options.codec == .ac3 ? min(rate, 48000) : rate)"] }
        if let count = options.channels { result += ["-ac:a:\(position)", "\(count)"] }
        return result
    }

    private func audioPlan(_ preset: Preset, _ media: MediaInfo, _ source: URL, _ output: URL) throws -> CommandPlan {
        guard !media.audio.isEmpty else { throw Issue(.noAudio) }
        var steps: [CommandStep] = [], arguments = Self.start + ["-i", Self.file(source)]
        var cover: [String] = []
        if preset.container.holdsCover, preset.keepsMetadata {
            if let stream = media.cover { cover = ["-map", "0:\(stream.index)", "-c:v", "copy", "-disposition:v:0", "attached_pic"] }
            else if let stream = media.video, context.makesCover {
                let filters = (stream.isHDR && context.engine.canToneMap ? [toneMapper] : []) + ["scale='min(1000,iw)':-2"]
                steps.append(CommandStep(Self.start + ["-ss", Self.number(media.duration * 0.1), "-i", Self.file(source), "-map", "0:\(stream.index)", "-vf", filters.joined(separator: ","), "-frames:v", "1", "-q:v", "3", "-update", "1", Self.coverFile], weight: 0.05))
                arguments += ["-i", Self.coverFile]
                cover = ["-map", "1:0", "-c:v", "copy", "-disposition:v:0", "attached_pic"]
            }
        }
        arguments += audioArguments(preset, media) + cover
        if let threads = context.threads { arguments += ["-threads", "\(threads)"] }
        if preset.container == .mp3 { arguments += ["-id3v2_version", "3"] }
        arguments += metadataArguments(preset) + trailer(preset, media, output)
        steps.append(CommandStep(arguments, duration: length(preset, media)))
        return CommandPlan(steps: steps)
    }

    // MARK: Shared

    private func metadataArguments(_ preset: Preset) -> [String] {
        var result = preset.keepsMetadata ? ["-map_metadata", "0", "-map_chapters", "0"] : ["-map_metadata", "-1", "-map_chapters", "-1"]
        if let type = context.mediaType, preset.container.isMP4Family { result += ["-metadata", "media_type=\(type)"] }
        if !context.genre.isEmpty, context.mediaType != nil { result += ["-metadata", "genre=\(context.genre)"] }
        return result
    }

    private func trailer(_ preset: Preset, _ media: MediaInfo, _ output: URL) -> [String] {
        var result = preset.maxDuration.map { ["-t", Self.number($0)] } ?? []
        if preset.container.isMP4Family, preset.kind == .audio || preset.video.fastStart { result += ["-movflags", "+faststart"] }
        return result + ["-f", preset.container.muxer, Self.file(output)]
    }

    private func length(_ preset: Preset, _ media: MediaInfo) -> Double { preset.maxDuration.map { min($0, media.duration) } ?? media.duration }

    static func number(_ value: Double) -> String {
        if abs(value - 29.97) < 0.001 { return "30000/1001" }
        if abs(value - 23.976) < 0.001 { return "24000/1001" }
        if abs(value - 59.94) < 0.001 { return "60000/1001" }
        return value == value.rounded() ? "\(Int(value))" : String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: Estimates

    static func expectedKilobits(_ options: VideoOptions, _ media: MediaInfo) -> Double {
        guard let shown = media.displaySize else { return 0 }
        let size = options.size.map { options.scaling == .fit ? fitted(shown, into: $0) : $0 } ?? PixelSize(Int(shown.width), Int(shown.height))
        let pixels = Double(size.width * size.height) * (options.fps ?? media.video?.fps ?? 30)
        if options.codec == .prores { return pixels * 3.5 / 1000 }
        if options.codec == .gif { return pixels * 2.2 / 1000 }
        if options.codec == .copy { return (media.bitRate ?? 0) / 1000 }
        if options.rate == .bitRate { return Double(options.kilobits) }
        let bits: Double = switch options.codec { case .h264: 0.10; case .hevc: 0.065; case .av1: 0.045; case .vp9: 0.06; default: 0.12 }
        // Six steps of a rate factor double the size.
        return pixels * bits * pow(2, (Double(options.quality) - 65) * 0.3 / 6) / 1000
    }

    /// A rough guess, shown with "≈". Nil if there is nothing to base one on.
    public static func estimatedBytes(_ preset: Preset, _ media: MediaInfo) -> Int64? {
        guard preset.kind != .image, media.duration > 0 else { return nil }
        let duration = preset.maxDuration.map { min($0, media.duration) } ?? media.duration
        var kilobits = preset.kind == .video ? expectedKilobits(preset.video, media) : 0
        // Encoding again rarely makes a file much bigger than its source at the same size.
        if preset.kind == .video, preset.video.rate == .quality, preset.video.codec.usesQuality, let source = media.bitRate { kilobits = min(kilobits, source / 1000 * 1.2) }
        if preset.audio.codec != .none, let stream = media.audio.first {
            let rate = Double(preset.audio.sampleRate ?? stream.sampleRate ?? 48000), channels = Double(preset.audio.channels ?? stream.channels ?? 2)
            kilobits += preset.audio.codec.isLossless ? rate * channels * 16 / 1000 * (preset.audio.codec == .pcm ? 1 : 0.6) : Double(preset.audio.effectiveKilobits)
        }
        return kilobits > 0 ? Int64(kilobits * 1000 / 8 * duration) : nil
    }
}

extension Preset {
    /// H.264, MPEG-2 and GIF have no HDR, so for them the colors are always converted.
    public func toneMaps(_ media: MediaInfo) -> Bool {
        kind == .video && media.video?.isHDR == true && video.codec != .copy && (video.mapsHDRToSDR || [.h264, .mpeg2, .gif].contains(video.codec))
    }
}
