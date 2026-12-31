import Foundation

public struct PixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int
    public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }
    public var title: String { "\(width)×\(height)" }
}

public struct VideoOptions: Codable, Hashable, Sendable {
    public enum Scaling: String, Codable, CaseIterable, Sendable { case fit, fill, stretch }
    public enum Subtitles: String, Codable, CaseIterable, Sendable {
        /// Sidecar files and tracks in the source go in as a selectable track.
        case embed
        case burn
        /// Only the tracks that are already in the source.
        case copy
        case ignore
    }
    public enum Rate: String, Codable, CaseIterable, Sendable { case quality, bitRate }

    public var codec = VideoCodec.h264
    /// Follows the global switch unless this is off.
    public var allowsHardware = true
    public var rate = Rate.quality
    /// 0 to 100, translated to each encoder's own scale.
    public var quality = 65
    public var kilobits = 8000
    public var size: PixelSize?
    public var scaling = Scaling.fit
    public var fps: Double?
    public var mapsHDRToSDR = false
    public var subtitles = Subtitles.embed
    public var fastStart = true
    public init() {}
}

public struct AudioOptions: Codable, Hashable, Sendable {
    public enum Quality: String, Codable, CaseIterable, Sendable { case low, medium, high, lossless, custom }
    public var codec = AudioCodec.aac
    public var quality = Quality.high
    public var kilobits = 256
    public var sampleRate: Int?
    public var channels: Int?
    public var copiesCompatible = false
    public init() {}

    /// Kilobits per second for lossy codecs.
    public var effectiveKilobits: Int {
        let table: [Quality: Int] = switch codec {
        case .opus: [.low: 64, .medium: 96, .high: 160]
        case .ac3: [.low: 192, .medium: 384, .high: 448]
        case .mp3: [.low: 128, .medium: 192, .high: 320]
        default: [.low: 96, .medium: 160, .high: 256]
        }
        return quality == .custom ? min(max(kilobits, 32), codec == .ac3 ? 640 : codec == .mp3 ? 320 : 512) : table[quality] ?? table[.high]!
    }
}

public struct ImageOptions: Codable, Hashable, Sendable {
    public var format = ImageFormat.jpeg
    public var quality = 80
    /// The longer side. Pictures are never enlarged.
    public var maxDimension: Int?
    public var keepsMetadata = true
    public var keepsColorProfile = true
    public init() {}
}

public struct Preset: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case video, audio, image }

    public var id: String
    /// Empty for a built-in preset that was not renamed: its name is then translated.
    public var name = ""
    public var kind: Kind
    /// Shown in the main window's menu.
    public var isEnabled = true
    public var container = Container.mp4
    public var video = VideoOptions()
    public var audio = AudioOptions()
    public var image = ImageOptions()
    public var keepsMetadata = true
    /// Seconds after which the output ends, for ringtones.
    public var maxDuration: Double?

    public init(id: String = UUID().uuidString, name: String = "", kind: Kind) { self.id = id; self.name = name; self.kind = kind }

    public var isBuiltIn: Bool { Self.builtInIDs.contains(id) }
    public var fileExtension: String { kind == .image ? image.format.fileExtension : container.fileExtension }
    public var formatTitle: String { kind == .image ? image.format.title : container == .mkv || container == .mp4 || container == .mov ? video.codec == .copy ? container.title : "\(container.title) · \(video.codec.title)" : container.title }

    public func accepts(_ media: MediaKind) -> Bool {
        switch (kind, media) {
        case (.video, .video), (.audio, .audio), (.audio, .video), (.image, .image): true
        default: false
        }
    }

    /// Drops choices the container cannot hold.
    public mutating func normalize() {
        switch kind {
        case .image: return
        case .audio: if !container.isAudioOnly { container = .m4a }
        case .video:
            if container.isAudioOnly { container = .mp4 }
            if video.codec != .copy, !container.videoCodecs.contains(video.codec) { video.codec = container.videoCodecs[0] }
        }
        if !container.audioCodecs.contains(audio.codec) { audio.codec = container.audioCodecs[0] }
        if audio.quality == .lossless, !audio.codec.isLossless { audio.quality = .high }
        video.quality = min(max(video.quality, 0), 100)
        video.kilobits = min(max(video.kilobits, 100), 400_000)
        image.quality = min(max(image.quality, 1), 100)
        if let size = video.size { video.size = PixelSize(min(max(size.width, 16), 8192) & ~1, min(max(size.height, 16), 8192) & ~1) }
        if let fps = video.fps { video.fps = min(max(fps, 1), 240) }
    }
    public var normalized: Preset { var copy = self; copy.normalize(); return copy }
}

extension Preset {
    /// The device presets that "Turn on device presets" enables together.
    public static let deviceIDs = ["iphone1080", "iphone4k", "ipad", "ipadPro"]
    public static let builtIn: [Preset] = {
        func make(_ id: String, _ kind: Kind, enabled: Bool = true, _ change: (inout Preset) -> Void) -> Preset {
            var preset = Preset(id: id, kind: kind)
            preset.isEnabled = enabled
            change(&preset)
            return preset
        }
        func video(_ id: String, _ container: Container, _ codec: VideoCodec, enabled: Bool = true, _ change: (inout Preset) -> Void = { _ in }) -> Preset {
            make(id, .video, enabled: enabled) { $0.container = container; $0.video.codec = codec; $0.audio.copiesCompatible = true; change(&$0) }
        }
        func audio(_ id: String, _ container: Container, _ codec: AudioCodec, enabled: Bool = true, _ change: (inout Preset) -> Void = { _ in }) -> Preset {
            make(id, .audio, enabled: enabled) { $0.container = container; $0.audio.codec = codec; if codec.isLossless { $0.audio.quality = .lossless }; change(&$0) }
        }
        func image(_ id: String, _ format: ImageFormat, _ quality: Int) -> Preset { make(id, .image) { $0.image.format = format; $0.image.quality = quality } }
        return [
            video("h264", .mp4, .h264),
            video("hevc", .mp4, .hevc),
            video("av1", .mp4, .av1) { $0.video.quality = 55 },
            video("prores", .mov, .prores) { $0.audio.codec = .pcm; $0.audio.quality = .lossless },
            video("webm", .webm, .vp9) { $0.audio.codec = .opus; $0.video.quality = 60 },
            video("gif", .gif, .gif) { $0.audio.codec = .none; $0.video.size = PixelSize(480, 480); $0.video.fps = 15; $0.video.mapsHDRToSDR = true; $0.video.subtitles = .ignore },
            video("dvd", .dvd, .mpeg2) { $0.audio.codec = .ac3; $0.video.kilobits = 6000; $0.video.rate = .bitRate; $0.video.mapsHDRToSDR = true; $0.video.subtitles = .ignore },
            video("iphone1080", .mp4, .h264, enabled: false) { $0.video.size = PixelSize(1920, 1080); $0.video.mapsHDRToSDR = true },
            video("iphone4k", .mp4, .hevc, enabled: false) { $0.video.size = PixelSize(3840, 2160) },
            video("ipad", .mp4, .hevc, enabled: false) { $0.video.size = PixelSize(2360, 1640) },
            video("ipadPro", .mp4, .hevc, enabled: false) { $0.video.size = PixelSize(2752, 2064) },
            audio("aac", .m4a, .aac),
            audio("mp3", .mp3, .mp3),
            audio("flac", .flac, .flac),
            audio("alac", .m4a, .alac),
            audio("ringtone", .m4r, .aac) { $0.maxDuration = 30; $0.keepsMetadata = false },
            audio("opus", .opus, .opus, enabled: false),
            audio("wav", .wav, .pcm, enabled: false),
            image("heif", .heif, 75),
            image("webp", .webp, 80),
            image("jpeg", .jpeg, 85),
            image("png", .png, 100),
            image("avif", .avif, 65),
        ]
    }()
    static let builtInIDs = Set(builtIn.map(\.id))
}

/// Several presets under one name, with their own folder and file name ending.
public struct CustomGroup: Codable, Hashable, Identifiable, Sendable {
    public enum FollowUp: String, Codable, CaseIterable, Sendable { case none, webOptimize, hls }
    public var id: String
    public var name: String
    public var presetIDs: [String]
    /// Empty: where Settings says.
    public var folder: String
    public var suffix: String
    public var followUp: FollowUp
    public init(id: String = UUID().uuidString, name: String, presetIDs: [String] = [], folder: String = "", suffix: String = "", followUp: FollowUp = .none) {
        self.id = id; self.name = name; self.presetIDs = presetIDs; self.folder = folder; self.suffix = suffix; self.followUp = followUp
    }
}

/// The presets and groups, and how they are stored.
public struct Library: Codable, Hashable, Sendable {
    public var presets: [Preset]
    public var groups: [CustomGroup]
    public init(presets: [Preset] = Preset.builtIn, groups: [CustomGroup] = []) { self.presets = presets; self.groups = groups }

    public func preset(_ id: String?) -> Preset? { presets.first { $0.id == id } }

    /// Reads a stored library. Unreadable entries are dropped, and presets new in this version are added.
    public init(data: Data) {
        struct Stored: Decodable { let presets: [Lenient<Preset>]?, groups: [Lenient<CustomGroup>]? }
        let stored = try? JSONDecoder().decode(Stored.self, from: data)
        var seen = Set<String>()
        var presets = (stored?.presets ?? []).compactMap(\.value).map(\.normalized).filter { seen.insert($0.id).inserted }
        for (index, preset) in Preset.builtIn.enumerated() where !seen.contains(preset.id) { presets.insert(preset, at: min(index, presets.count)) }
        self.init(presets: presets, groups: (stored?.groups ?? []).compactMap(\.value))
    }

    public static func load(_ url: URL) -> Library { (try? Data(contentsOf: url)).map(Library.init(data:)) ?? Library() }
    public func save(_ url: URL) throws { try Self.encoder.encode(self).write(to: url, options: .atomic) }

    private static let encoder: JSONEncoder = { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return encoder }()

    // MARK: Sharing presets

    struct Export: Codable { var format = "recoden-presets"; var version = 1; var presets: [Preset] }
    public enum ImportFailure: Error { case notPresets }

    public static func export(_ presets: [Preset]) throws -> Data { try encoder.encode(Export(presets: presets)) }

    /// Imported presets get new identities, so they never replace one that is there.
    public static func imported(from data: Data) throws -> [Preset] {
        guard let export = try? JSONDecoder().decode(Export.self, from: data), export.format == "recoden-presets", !export.presets.isEmpty else { throw ImportFailure.notPresets }
        return export.presets.map { preset in
            var copy = preset.normalized
            if copy.name.isEmpty { copy.name = copy.formatTitle }
            copy.id = UUID().uuidString
            copy.isEnabled = true
            return copy
        }
    }
}

struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

extension Preset {
    /// What the installed FFmpeg lacks for this preset. Whether HDR matters is known once a file has been read.
    public func missing(in engine: EngineCapabilities?, media: MediaInfo? = nil, hasSubtitles: Bool = true) -> [MissingPiece] {
        if kind == .image { return image.format == .webp && engine?.supports(.webP) != true ? [.webP] : [] }
        guard let engine else { return [.engine] }
        var result: [MissingPiece] = []
        if kind == .video {
            if video.codec != .copy, engine.encoder(for: video.codec, preferHardware: video.allowsHardware) == nil { result.append(.videoEncoder(video.codec)) }
            if video.subtitles == .burn, hasSubtitles, !engine.canBurnSubtitles { result.append(.subtitleBurner) }
            if let media, toneMaps(media), !engine.canToneMap { result.append(.toneMapper) }
        }
        if audio.codec != .none, engine.encoder(for: audio.codec) == nil { result.append(.audioEncoder(audio.codec)) }
        return result
    }
}
