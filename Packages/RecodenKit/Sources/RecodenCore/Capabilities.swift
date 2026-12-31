import Foundation

/// What the installed FFmpeg can really do, read from its own lists. Nothing is assumed.
public struct EngineCapabilities: Codable, Hashable, Sendable {
    public var version = ""
    public var encoders: Set<String> = []
    public var filters: Set<String> = []
    public var muxers: Set<String> = []
    public var accelerators: Set<String> = []
    public var bitstreamFilters: Set<String> = []
    /// The built-in scaler can convert between HDR and SDR (FFmpeg 8 and later).
    public var scalerConvertsHDR = false
    /// `cwebp` from Homebrew, for a build without libwebp.
    public var webPTool: String?
    public init() {}

    /// Lines such as ` V....D libx264   H.264 / AVC`. `flags` are the characters the first column may contain.
    public static func names(in listing: String) -> Set<String> {
        var result = Set<String>()
        for line in listing.split(whereSeparator: \.isNewline) where line.hasPrefix(" ") {
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            // The legend reads ` V..... = Video`.
            guard words.count >= 2, words[1] != "=", words[0].allSatisfy({ $0 == "." || $0.isUppercase || $0 == "|" }) else { continue }
            for name in words[1].split(separator: ",") { result.insert(String(name)) }
        }
        return result
    }

    /// A heading, then one name per line, as `-hwaccels` and `-bsfs` print.
    public static func plainNames(in listing: String) -> Set<String> {
        Set(listing.split(whereSeparator: \.isNewline).dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains(" ") })
    }

    public static func version(in output: String) -> String? {
        let words = output.split(whereSeparator: \.isNewline).first?.split(separator: " ") ?? []
        return words.count > 2 && words[1] == "version" ? String(words[2]) : nil
    }

    public func has(_ encoder: String) -> Bool { encoders.contains(encoder) }
    public var canBurnSubtitles: Bool { filters.contains("subtitles") }
    public var canToneMap: Bool { (filters.contains("zscale") && filters.contains("tonemap")) || scalerConvertsHDR }

    /// The first encoder in the ladder that this build has.
    public func encoder(for codec: VideoCodec, preferHardware: Bool) -> String? {
        let software = codec.softwareEncoders.first(where: has), hardware = codec.hardwareEncoder.flatMap { has($0) ? $0 : nil }
        return preferHardware ? hardware ?? software : software ?? hardware
    }
    public func encoder(for codec: AudioCodec) -> String? { codec.encoders.first(where: has) }

    /// The capability chips on the Engines page.
    public enum Feature: String, CaseIterable, Sendable { case videoToolbox, x264, x265, svtAV1, vp9, webP, libass, hdr }
    public func supports(_ feature: Feature) -> Bool {
        switch feature {
        case .videoToolbox: has("h264_videotoolbox") || has("hevc_videotoolbox")
        case .x264: has("libx264")
        case .x265: has("libx265")
        case .svtAV1: has("libsvtav1")
        case .vp9: has("libvpx-vp9")
        case .webP: has("libwebp") || webPTool != nil
        case .libass: canBurnSubtitles
        case .hdr: canToneMap
        }
    }
}

/// Something a preset needs and the installed FFmpeg does not have.
public enum MissingPiece: Hashable, Sendable {
    case engine, videoEncoder(VideoCodec), audioEncoder(AudioCodec), webP, subtitleBurner, toneMapper

    public var id: String {
        switch self {
        case .engine: "engine"
        case .videoEncoder: "videoEncoder"
        case .audioEncoder: "audioEncoder"
        case .webP: "webP"
        case .subtitleBurner: "subtitleBurner"
        case .toneMapper: "toneMapper"
        }
    }
    public var detail: String {
        switch self {
        case .videoEncoder(let codec): codec.title
        case .audioEncoder(let codec): codec.title
        default: ""
        }
    }
    /// The Homebrew formula that brings it. The standard ffmpeg formula leaves out libass, libwebp and zimg.
    public var formula: String { self == .engine ? "ffmpeg" : self == .webP ? "webp" : "ffmpeg-full" }
}
