import Foundation

/// The FFmpeg runs behind the workshop tools.
extension CommandBuilder {
    private func h264(quality: Int = 70) -> [String]? {
        guard let encoder = context.engine.encoder(for: .h264, preferHardware: context.prefersHardware) else { return nil }
        if encoder == "libx264" { return ["-c:v", encoder, "-preset", "medium", "-crf", "\(40 - quality * 3 / 10)", "-pix_fmt", "yuv420p"] }
        return ["-c:v", encoder, "-allow_sw", "1"] + (context.isAppleSilicon ? ["-q:v", "\(15 + quality * 7 / 10)"] : ["-b:v", "8000k"]) + ["-pix_fmt", "yuv420p"]
    }
    private func aac(_ kilobits: Int = 192, channels: Int = 2) -> [String] { ["-c:a", channels > 2 && context.engine.has("aac") ? "aac" : context.engine.encoder(for: .aac) ?? "aac", "-b:a", "\(kilobits)k"] }

    /// `picture` is a PNG or JPEG in the work folder, already in the size of the film.
    public func audioToVideo(_ options: AudioToVideoOptions, media: MediaInfo, source: URL, picture: String, output: URL) throws -> CommandPlan {
        guard let audio = media.audio.first else { throw Issue(.noAudio) }
        guard let video = h264() else { throw Issue(MissingPiece.videoEncoder(.h264)) }
        let size = options.size
        var arguments = Self.start + ["-loop", "1", "-framerate", options.showsWaveform ? "25" : "2", "-i", picture, "-i", Self.file(source)]
        if options.showsWaveform {
            let height = max(2, size.height / 5 & ~1)
            arguments += ["-filter_complex", "[1:\(audio.index)]showwaves=s=\(size.width)x\(height):mode=cline:rate=25:colors=0x6DAAD9,format=rgba[w];[0:v][w]overlay=0:H-h-H/12:shortest=1,format=yuv420p[v]", "-map", "[v]"]
        } else { arguments += ["-map", "0:v"] }
        arguments += ["-map", "1:\(audio.index)"] + video
        arguments += options.container.copyableAudio.contains(audio.codec) ? ["-c:a", "copy"] : aac(256, channels: audio.channels ?? 2)
        arguments += ["-map_metadata", "1", "-t", Self.number(media.duration)] + (options.container == .mp4 ? ["-movflags", "+faststart"] : [])
        return CommandPlan(steps: [CommandStep(arguments + ["-f", options.container.muxer, Self.file(output)], duration: media.duration)], encoder: video[1])
    }

    /// The color becomes transparent, and the picture is laid over the new color.
    public func colorReplace(_ options: ColorReplaceOptions, media: MediaInfo, source: URL, output: URL) throws -> CommandPlan {
        guard let stream = media.video else { throw Issue(.noVideo) }
        guard let video = h264(quality: 80) else { throw Issue(MissingPiece.videoEncoder(.h264)) }
        func hex(_ color: UInt32) -> String { String(format: "0x%06X", color & 0xFFFFFF) }
        func amount(_ value: Double, _ lowest: Double) -> String { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), min(1, max(lowest, value / 100))) }
        let before = (stream.isHDR && context.engine.canToneMap ? toneMapper + "," : "") + "crop=trunc(iw/2)*2:trunc(ih/2)*2,format=rgba"
        let graph = "[0:\(stream.index)]\(before),split[a][b];[b]drawbox=color=\(hex(options.to)):t=fill[under];[a]colorkey=\(hex(options.from)):\(amount(options.tolerance, 0.00001)):\(amount(options.smoothness, 0))[over];[under][over]overlay=format=rgb,format=yuv420p[v]"
        var arguments = Self.start + ["-i", Self.file(source), "-filter_complex", graph, "-map", "[v]"]
        if let audio = media.audio.first { arguments += ["-map", "0:\(audio.index)"] + (Container.mp4.copyableAudio.contains(audio.codec) ? ["-c:a", "copy"] : aac(channels: audio.channels ?? 2)) }
        arguments += video + ["-map_metadata", "0", "-movflags", "+faststart", "-f", "mp4", Self.file(output)]
        return CommandPlan(steps: [CommandStep(arguments, duration: media.duration)], encoder: video[1])
    }

    /// The extension a piece gets. Copying keeps the format; exact cuts need one that can be written again.
    public static func cutExtension(_ source: URL, mode: CutterOptions.Mode, media: MediaInfo) -> String {
        let ext = source.pathExtension.lowercased()
        if mode == .copy { return ["m4b"].contains(ext) ? "m4a" : ext.isEmpty ? "mkv" : ext }
        if media.video != nil { return "mp4" }
        return media.audio.first.map { ["flac", "alac", "ape", "wavpack", "tta"].contains($0.codec) || $0.codec.hasPrefix("pcm") } == true ? "flac" : "m4a"
    }

    public func cut(_ segment: Segment, number: Int, of count: Int, album: String?, mode: CutterOptions.Mode, media: MediaInfo, source: URL, output: URL) throws -> CommandPlan {
        let end = min(segment.end ?? media.duration, media.duration > 0 ? media.duration : .infinity)
        guard end > segment.start, end.isFinite else { throw Issue(.badSegments) }
        let length = end - segment.start
        // Before the input, FFmpeg jumps to the start instead of reading everything up to it.
        var arguments = Self.start + ["-ss", Self.number(segment.start), "-i", Self.file(source), "-t", Self.number(length)]
        var encoder: String?
        if let video = media.video { arguments += ["-map", "0:\(video.index)"] }
        for audio in media.audio { arguments += ["-map", "0:\(audio.index)"] }
        let holdsCover = ["flac", "mp3", "m4a"].contains(output.pathExtension.lowercased())
        if media.video == nil, holdsCover, let cover = media.cover { arguments += ["-map", "0:\(cover.index)", "-disposition:v:0", "attached_pic"] }
        if mode == .copy {
            arguments += ["-c", "copy", "-avoid_negative_ts", "make_zero"]
        } else {
            if media.video != nil {
                guard let video = h264(quality: 80) else { throw Issue(MissingPiece.videoEncoder(.h264)) }
                arguments += video + aac(256, channels: media.audio.first?.channels ?? 2)
                encoder = video[1]
            } else { arguments += (output.pathExtension == "flac" ? ["-c:a", "flac"] : aac(256, channels: media.audio.first?.channels ?? 2)) + ["-c:v", "copy"] }
        }
        arguments += ["-map_metadata", "0", "-map_chapters", "-1", "-metadata", "track=\(number)/\(count)"]
        if let title = segment.title { arguments += ["-metadata", "title=\(title)"] }
        if let artist = segment.artist { arguments += ["-metadata", "artist=\(artist)"] }
        if let album { arguments += ["-metadata", "album=\(album)"] }
        if ["mp4", "m4a", "mov", "m4v"].contains(output.pathExtension) { arguments += ["-movflags", "+faststart"] }
        return CommandPlan(steps: [CommandStep(arguments + [Self.file(output)], duration: length)], encoder: encoder)
    }

    /// Writes master.m3u8 and a folder for each rung into the folder FFmpeg runs in.
    public func hls(_ options: HLSOptions, media: MediaInfo, source: URL) throws -> CommandPlan {
        guard let stream = media.video, let shown = media.displaySize else { throw Issue(.noVideo) }
        guard let encoder = context.engine.encoder(for: .h264, preferHardware: context.prefersHardware) else { throw Issue(MissingPiece.videoEncoder(.h264)) }
        let rungs = options.rungs(sourceHeight: Int(min(shown.width, shown.height))), audio = media.audio.first
        let upright = shown.height > shown.width
        var graph = "[0:\(stream.index)]" + (stream.isHDR && context.engine.canToneMap ? toneMapper + "," : "") + "format=yuv420p,split=\(rungs.count)" + rungs.indices.map { "[s\($0)]" }.joined()
        for (index, rung) in rungs.enumerated() { graph += ";[s\(index)]scale=\(upright ? "\(rung):-2" : "-2:\(rung)"),setsar=1[v\(index)]" }
        var arguments = Self.start + ["-i", Self.file(source), "-filter_complex", graph]
        for index in rungs.indices { arguments += ["-map", "[v\(index)]"]; if let audio { arguments += ["-map", "0:\(audio.index)"] } }
        arguments += ["-c:v", encoder] + (encoder == "libx264" ? ["-preset", "medium", "-sc_threshold", "0"] : ["-allow_sw", "1"]) + ["-pix_fmt", "yuv420p"]
        for (index, rung) in rungs.enumerated() {
            let rate = HLSOptions.kilobits(rung)
            arguments += ["-b:v:\(index)", "\(rate)k", "-maxrate:v:\(index)", "\(rate * 12 / 10)k", "-bufsize:v:\(index)", "\(rate * 2)k"]
        }
        if audio != nil { arguments += aac(128) + ["-ac", "2"] }
        let seconds = min(max(options.segmentSeconds, 2), 20)
        arguments += ["-force_key_frames", "expr:gte(t,n_forced*\(seconds))", "-map_metadata", "-1", "-f", "hls", "-hls_time", "\(seconds)", "-hls_playlist_type", "vod", "-hls_flags", "independent_segments",
                      "-hls_segment_filename", "%v/segment_%04d.ts", "-master_pl_name", "master.m3u8",
                      "-var_stream_map", rungs.enumerated().map { "v:\($0.offset)" + (audio == nil ? "" : ",a:\($0.offset)") + ",name:\($0.element)p" }.joined(separator: " "), "%v/index.m3u8"]
        return CommandPlan(steps: [CommandStep(arguments, duration: media.duration)], encoder: encoder)
    }

    /// Prints the timing fields of the stream header, for `frameRate(inTrace:)`.
    public static func traceHeaders(_ source: URL, isHEVC: Bool) -> [String] {
        ["-hide_banner", "-nostdin", "-loglevel", "info", "-f", isHEVC ? "hevc" : "h264", "-i", file(source), "-c", "copy", "-bsf:v", "trace_headers", "-frames:v", "1", "-f", "null", "-"]
    }
    /// Cameras often leave the timing out. H.264 counts fields, so its clock runs twice as fast.
    public static func frameRate(inTrace log: String, isHEVC: Bool) -> Double? {
        func value(_ name: String) -> Double? {
            guard let line = log.split(whereSeparator: \.isNewline).first(where: { $0.contains(name) }) else { return nil }
            return line.split(separator: "=").last.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
        guard let scale = value("time_scale"), let units = value("num_units_in_tick"), scale > 0, units > 0 else { return nil }
        let rate = scale / units / (isHEVC ? 1 : 2)
        return (1...240).contains(rate) ? rate : nil
    }

    public func ipCamera(fps: Double, isHEVC: Bool, bytes: Int64, source: URL, output: URL) throws -> CommandPlan {
        var arguments = Self.start + ["-f", isHEVC ? "hevc" : "h264", "-framerate", Self.number(fps), "-i", Self.file(source), "-c", "copy"]
        // Raw streams have no display times. Without this filter, streams with B-frames play in the wrong order.
        if context.engine.bitstreamFilters.contains("dts2pts") { arguments += ["-bsf:v", "dts2pts"] } else { arguments.insert(contentsOf: ["-fflags", "+genpts"], at: Self.start.count) }
        if isHEVC { arguments += ["-tag:v", "hvc1"] }
        return CommandPlan(steps: [CommandStep(arguments + ["-movflags", "+faststart", "-f", "mp4", Self.file(output)])])
    }

    public func webOptimize(media: MediaInfo, source: URL, output: URL) -> CommandPlan {
        // Time code and other data tracks have no place in every MP4 file.
        var arguments = Self.start + ["-i", Self.file(source)]
        for stream in media.streams where [.video, .audio, .subtitle].contains(stream.kind) { arguments += ["-map", "0:\(stream.index)"] }
        arguments += ["-c", "copy", "-map_metadata", "0", "-movflags", "+faststart", "-f", output.pathExtension.lowercased() == "mov" ? "mov" : ["m4a", "m4b"].contains(output.pathExtension.lowercased()) ? "ipod" : "mp4"]
        if media.video?.codec == "hevc" { arguments += ["-tag:v:0", "hvc1"] }
        return CommandPlan(steps: [CommandStep(arguments + [Self.file(output)], duration: media.duration)])
    }

    /// `cover` is a JPEG in the work folder.
    public func metadata(_ options: MetadataOptions, cover: String?, media: MediaInfo, source: URL, output: URL) -> CommandPlan {
        var arguments = Self.start + ["-i", Self.file(source)]
        if let cover { arguments += ["-i", cover] }
        var pictures = 0
        for stream in media.streams where [.video, .audio, .subtitle].contains(stream.kind) {
            if stream.isCover && (cover != nil || options.removesCover) { continue }
            arguments += ["-map", "0:\(stream.index)"]
            if stream.kind == .video { pictures += 1 }
        }
        if cover != nil { arguments += ["-map", "1:0", "-disposition:v:\(pictures)", "attached_pic"] }
        arguments += ["-c", "copy", "-map_metadata", "0", "-map_chapters", "0"]
        // An empty value removes the field.
        for field in MetadataOptions.Field.allCases { if let value = options.fields[field.rawValue] { arguments += ["-metadata", "\(field.rawValue)=\(value)"] } }
        let ext = output.pathExtension.lowercased()
        if ext == "mp3" { arguments += ["-id3v2_version", "3", "-f", "mp3"] } else { arguments += ["-movflags", "+faststart", "-f", ["m4a", "m4b"].contains(ext) ? "ipod" : ext == "mov" ? "mov" : "mp4"] }
        return CommandPlan(steps: [CommandStep(arguments + [Self.file(output)], duration: media.duration)])
    }
}
