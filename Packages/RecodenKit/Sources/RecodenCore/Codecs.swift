import Foundation

public enum VideoCodec: String, Codable, CaseIterable, Sendable {
    case h264, hevc, av1, prores, vp9, mpeg2, gif, copy

    public var title: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC (H.265)"
        case .av1: "AV1"
        case .prores: "ProRes"
        case .vp9: "VP9"
        case .mpeg2: "MPEG-2"
        case .gif: "GIF"
        case .copy: "Copy"
        }
    }
    public var hardwareEncoder: String? {
        switch self {
        case .h264: "h264_videotoolbox"
        case .hevc: "hevc_videotoolbox"
        case .prores: "prores_videotoolbox"
        default: nil
        }
    }
    public var softwareEncoders: [String] {
        switch self {
        case .h264: ["libx264"]
        case .hevc: ["libx265"]
        case .av1: ["libsvtav1", "libaom-av1", "librav1e"]
        case .prores: ["prores_ks", "prores"]
        case .vp9: ["libvpx-vp9"]
        case .mpeg2: ["mpeg2video"]
        case .gif: ["gif"]
        case .copy: []
        }
    }
    public var usesQuality: Bool { self != .prores && self != .gif && self != .copy && self != .mpeg2 }
    /// How ffprobe names it.
    public var probeName: String { self == .mpeg2 ? "mpeg2video" : rawValue }
}

public enum AudioCodec: String, Codable, CaseIterable, Sendable {
    case aac, mp3, flac, alac, opus, pcm, ac3, none

    public var title: String {
        switch self {
        case .aac: "AAC"
        case .mp3: "MP3"
        case .flac: "FLAC"
        case .alac: "ALAC"
        case .opus: "Opus"
        case .pcm: "PCM"
        case .ac3: "AC-3"
        case .none: "–"
        }
    }
    /// Apple's own AAC encoder sounds better than FFmpeg's at the same size.
    public var encoders: [String] {
        switch self {
        case .aac: ["aac_at", "aac"]
        case .mp3: ["libmp3lame", "mp3_mf"]
        case .flac: ["flac"]
        case .alac: ["alac", "alac_at"]
        case .opus: ["libopus"]
        case .pcm: ["pcm_s16le"]
        case .ac3: ["ac3"]
        case .none: []
        }
    }
    public var isLossless: Bool { self == .flac || self == .alac || self == .pcm }
}

public enum Container: String, Codable, CaseIterable, Sendable {
    case mp4, mov, mkv, webm, gif, dvd, m4a, m4r, mp3, flac, opus, wav

    public var fileExtension: String { self == .dvd ? "mpg" : rawValue }
    public var title: String { self == .dvd ? "DVD (MPG)" : rawValue.uppercased() }
    public var muxer: String {
        switch self {
        case .mkv: "matroska"
        case .m4a, .m4r: "ipod"
        default: rawValue
        }
    }
    public var isAudioOnly: Bool { [.m4a, .m4r, .mp3, .flac, .opus, .wav].contains(self) }
    /// Files whose index can go to the front.
    public var isMP4Family: Bool { [.mp4, .mov, .m4a, .m4r].contains(self) }
    public var holdsCover: Bool { [.m4a, .m4r, .mp3, .flac].contains(self) }

    public var videoCodecs: [VideoCodec] {
        switch self {
        case .mp4: [.h264, .hevc, .av1]
        case .mov: [.h264, .hevc, .prores]
        case .mkv: [.h264, .hevc, .av1, .vp9, .prores]
        case .webm: [.vp9, .av1]
        case .gif: [.gif]
        case .dvd: [.mpeg2]
        default: []
        }
    }
    public var audioCodecs: [AudioCodec] {
        switch self {
        case .mp4: [.aac, .alac, .ac3, .mp3, .opus, .flac, .none]
        case .mov: [.aac, .alac, .ac3, .pcm, .none]
        case .mkv: [.aac, .alac, .ac3, .mp3, .opus, .flac, .pcm, .none]
        case .webm: [.opus, .none]
        case .gif: [.none]
        case .dvd: [.ac3, .none]
        case .m4a: [.aac, .alac]
        case .m4r: [.aac]
        case .mp3: [.mp3]
        case .flac: [.flac]
        case .opus: [.opus]
        case .wav: [.pcm]
        }
    }
    /// Codecs, as ffprobe names them, that can go into this container without encoding again.
    public var copyableAudio: Set<String> {
        switch self {
        case .mp4: ["aac", "alac", "ac3", "eac3", "mp3"]
        case .mov: ["aac", "alac", "ac3", "eac3", "mp3", "pcm_s16le", "pcm_s24le"]
        case .mkv: ["aac", "alac", "ac3", "eac3", "mp3", "opus", "vorbis", "flac", "dts", "truehd", "pcm_s16le", "pcm_s24le"]
        case .webm: ["opus", "vorbis"]
        case .m4a: ["aac", "alac"]
        case .m4r: ["aac"]
        case .mp3: ["mp3"]
        case .flac: ["flac"]
        case .opus: ["opus"]
        case .wav: ["pcm_s16le", "pcm_s24le"]
        case .dvd: ["ac3"]
        case .gif: []
        }
    }
    /// The codec for text subtitles, or nil if the container has none.
    public var subtitleCodec: String? {
        switch self {
        case .mp4, .mov: "mov_text"
        case .mkv: "srt"
        case .webm: "webvtt"
        default: nil
        }
    }
}

public enum ImageFormat: String, Codable, CaseIterable, Sendable {
    case heif, webp, jpeg, png, avif, tiff
    public var fileExtension: String { self == .heif ? "heic" : self == .jpeg ? "jpg" : rawValue }
    public var title: String { rawValue.uppercased() }
    /// The type for ImageIO. It cannot write WebP.
    public var typeIdentifier: String? {
        switch self {
        case .heif: "public.heic"
        case .webp: nil
        case .jpeg: "public.jpeg"
        case .png: "public.png"
        case .avif: "public.avif"
        case .tiff: "public.tiff"
        }
    }
    public var usesQuality: Bool { self != .png && self != .tiff }
}
