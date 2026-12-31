import Foundation

public enum MediaKind: String, Codable, CaseIterable, Sendable { case video, audio, image, document }

/// What ffprobe reports about a file, reduced to what Recoden needs.
public struct MediaInfo: Codable, Hashable, Sendable {
    public struct Stream: Codable, Hashable, Sendable, Identifiable {
        public enum Kind: String, Codable, Sendable { case video, audio, subtitle, data, attachment, other }
        public var id: Int { index }
        public var index = 0
        public var kind = Kind.other
        public var codec = ""
        public var profile: String?
        public var width: Int?
        public var height: Int?
        public var fps: Double?
        public var pixelFormat: String?
        public var transfer: String?
        public var primaries: String?
        public var displayAspect: Double?
        /// Clockwise degrees a player turns the picture by.
        public var rotation = 0
        public var sampleRate: Int?
        public var channels: Int?
        public var channelLayout: String?
        public var bitRate: Double?
        public var language: String?
        public var title: String?
        public var isCover = false
        public init() {}

        public var isHDR: Bool { transfer == "smpte2084" || transfer == "arib-std-b67" }
        public var isTenBit: Bool { pixelFormat.map { $0.contains("10") || $0.contains("12") || $0.hasPrefix("p01") || $0.hasPrefix("p21") } ?? false }
        /// Bitmap subtitles cannot become text.
        public var isTextSubtitle: Bool { ["subrip", "srt", "ass", "ssa", "mov_text", "webvtt", "text"].contains(codec) }
    }

    public struct Chapter: Codable, Hashable, Sendable {
        public var start: Double
        public var end: Double
        public var title: String?
        public init(start: Double, end: Double, title: String?) { self.start = start; self.end = end; self.title = title }
    }

    public var format = ""
    public var formatName = ""
    public var duration = 0.0
    public var size: Int64 = 0
    public var bitRate: Double?
    public var streams: [Stream] = []
    public var chapters: [Chapter] = []
    public var tags: [String: String] = [:]
    public init() {}

    /// The moving picture. Cover art is also a video stream, but not this one.
    public var video: Stream? { streams.first { $0.kind == .video && !$0.isCover } }
    public var cover: Stream? { streams.first { $0.kind == .video && $0.isCover } }
    public var audio: [Stream] { streams.filter { $0.kind == .audio } }
    public var subtitles: [Stream] { streams.filter { $0.kind == .subtitle } }

    /// Width and height as shown on screen, after rotation and with square pixels.
    public var displaySize: CGSize? {
        guard let video, let width = video.width, let height = video.height, width > 0, height > 0 else { return nil }
        var size = CGSize(width: Double(width), height: Double(height))
        if let aspect = video.displayAspect, aspect > 0 { size.width = size.height * aspect }
        return video.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }
}

extension MediaInfo {
    public init(json: Data) throws {
        struct Output: Decodable {
            struct Stream: Decodable {
                struct SideData: Decodable { let rotation: Double? }
                let index: Int?, codec_name, codec_type, profile, pix_fmt, color_transfer, color_primaries, display_aspect_ratio, sample_rate, bit_rate, channel_layout, avg_frame_rate, r_frame_rate: String?
                let width, height, channels: Int?
                let tags: [String: String]?, disposition: [String: Int]?, side_data_list: [SideData]?
            }
            struct Format: Decodable { let format_name, format_long_name, duration, size, bit_rate: String?; let tags: [String: String]? }
            struct Chapter: Decodable { let start_time, end_time: String?; let tags: [String: String]? }
            let streams: [Stream]?, format: Format?, chapters: [Chapter]?
        }
        let output = try JSONDecoder().decode(Output.self, from: json)
        self.init()
        format = output.format?.format_long_name ?? output.format?.format_name ?? ""
        formatName = output.format?.format_name ?? ""
        duration = output.format?.duration.flatMap(Double.init) ?? 0
        size = output.format?.size.flatMap { Int64($0) } ?? 0
        bitRate = output.format?.bit_rate.flatMap(Double.init)
        tags = Self.lowercased(output.format?.tags)
        streams = (output.streams ?? []).map { raw in
            var stream = Stream()
            stream.index = raw.index ?? 0
            stream.kind = Stream.Kind(rawValue: raw.codec_type ?? "") ?? .other
            stream.codec = raw.codec_name ?? ""
            stream.profile = raw.profile
            stream.width = raw.width
            stream.height = raw.height
            stream.fps = Self.ratio(raw.avg_frame_rate, "/") ?? Self.ratio(raw.r_frame_rate, "/")
            stream.pixelFormat = raw.pix_fmt
            stream.transfer = raw.color_transfer
            stream.primaries = raw.color_primaries
            stream.displayAspect = Self.ratio(raw.display_aspect_ratio, ":")
            stream.sampleRate = raw.sample_rate.flatMap { Int($0) }
            stream.channels = raw.channels
            stream.channelLayout = raw.channel_layout
            stream.bitRate = raw.bit_rate.flatMap(Double.init)
            let tags = Self.lowercased(raw.tags)
            stream.language = tags["language"].flatMap { $0 == "und" ? nil : $0 }
            stream.title = tags["title"]
            stream.isCover = raw.disposition?["attached_pic"] == 1
            let turn = raw.side_data_list?.compactMap(\.rotation).first.map { -$0 } ?? tags["rotate"].flatMap(Double.init) ?? 0
            stream.rotation = ((Int(turn.rounded()) % 360) + 360) % 360
            return stream
        }
        chapters = (output.chapters ?? []).compactMap { raw in
            guard let start = raw.start_time.flatMap(Double.init), let end = raw.end_time.flatMap(Double.init), end > start else { return nil }
            return Chapter(start: start, end: end, title: raw.tags?["title"])
        }
    }

    private static func lowercased(_ tags: [String: String]?) -> [String: String] {
        Dictionary((tags ?? [:]).map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    static func ratio(_ text: String?, _ separator: Character) -> Double? {
        guard let parts = text?.split(separator: separator).compactMap({ Double($0) }), parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return parts[0] / parts[1]
    }
}

/// Sorts files by extension, before anything has been read from them.
public enum FileTypes {
    public static let video: Set<String> = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "asf", "flv", "f4v", "mpg", "mpeg", "m2v", "vob", "ts", "mts", "m2ts", "3gp", "3g2", "ogv", "mxf", "dv", "rm", "rmvb", "divx", "264", "h264", "265", "h265", "hevc", "y4m"]
    public static let audio: Set<String> = ["mp3", "m4a", "m4b", "m4r", "aac", "flac", "alac", "wav", "aif", "aiff", "aifc", "caf", "ogg", "oga", "opus", "wma", "ac3", "eac3", "dts", "ape", "wv", "tta", "amr", "mka", "au", "dsf", "dff"]
    public static let image: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "avif", "tif", "tiff", "bmp", "jp2", "psd", "ico", "icns", "tga", "exr", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"]
    public static let subtitle: Set<String> = ["srt", "ass", "ssa", "vtt"]
    public static let segments: Set<String> = ["cue", "edl"]
    /// GIF is a picture and a film. Recoden treats it as a film, since that is what people convert it to.
    public static func kind(of url: URL) -> MediaKind? {
        let ext = url.pathExtension.lowercased()
        if video.contains(ext) || ext == "gif" { return .video }
        if audio.contains(ext) { return .audio }
        if image.contains(ext) { return .image }
        return ext == "pdf" ? .document : nil
    }
}
