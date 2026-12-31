import Foundation

/// A failure in words the user can act on. The raw log stays with the job.
public struct Issue: Error, Codable, Hashable, Sendable {
    public enum Code: String, Codable, CaseIterable, Sendable {
        case engineMissing, encoderMissing, webPMissing, burnerMissing, toneMapMissing
        case fileMissing, unreadable, noVideo, noAudio, unsupportedImage, unsupportedPDF, lockedPDF
        case diskFull, noPermission, folderMissing
        case audioNotAllowed, subtitleNotAllowed, codecNotAllowed, hardwareFailed, badSize
        case noChapters, badSegments, outputEmpty, crashed, unknown
    }
    public enum Remedy: String, Codable, Sendable { case openEngines, chooseFolder, encodeAudio, useMKV, useSoftware, ignoreSubtitles, retry }

    public var code: Code
    public var detail: String
    public init(_ code: Code, detail: String = "") { self.code = code; self.detail = detail }

    public var remedy: Remedy {
        switch code {
        case .engineMissing, .encoderMissing, .webPMissing, .toneMapMissing, .burnerMissing: .openEngines
        case .diskFull, .noPermission, .folderMissing: .chooseFolder
        case .audioNotAllowed: .encodeAudio
        case .codecNotAllowed: .useMKV
        case .subtitleNotAllowed: .ignoreSubtitles
        case .hardwareFailed: .useSoftware
        default: .retry
        }
    }

    public init(_ missing: MissingPiece) {
        let code: Code = switch missing {
        case .engine: .engineMissing
        case .videoEncoder, .audioEncoder: .encoderMissing
        case .webP: .webPMissing
        case .subtitleBurner: .burnerMissing
        case .toneMapper: .toneMapMissing
        }
        self.init(code, detail: missing.detail)
    }

    /// Reads what FFmpeg wrote. The most specific message wins, whatever line it is on.
    public static func diagnose(_ log: [String], status: Int32) -> Issue {
        let text = log.joined(separator: "\n").lowercased()
        func has(_ parts: String...) -> Bool { parts.contains(where: text.contains) }
        func quoted(after marker: String) -> String {
            guard let line = log.first(where: { $0.lowercased().contains(marker) }), let start = line.firstIndex(of: "'"), let end = line[line.index(after: start)...].firstIndex(of: "'") else { return "" }
            return String(line[line.index(after: start)..<end])
        }
        if has("no space left on device", "disk quota exceeded") { return Issue(.diskFull) }
        if has("unknown encoder") { return Issue(.encoderMissing, detail: quoted(after: "unknown encoder")) }
        if has("no such filter: 'subtitles'", "no such filter: 'ass'") { return Issue(.burnerMissing) }
        if has("no such filter: 'zscale'", "no such filter: 'tonemap'") { return Issue(.toneMapMissing) }
        if has("operation not permitted", "permission denied", "read-only file system") { return Issue(.noPermission) }
        if has("videotoolbox") && has("cannot create compression session", "error encoding frame", "qscale not available", "error while opening encoder", "could not open encoder", "cannot prepare encoder") { return Issue(.hardwareFailed) }
        if has("only vp8 or vp9 or av1 video", "could not find tag for codec", "codec not currently supported in container", "incorrect codec parameters") {
            if has("subtitle") && !has("only vp8") { return Issue(.subtitleNotAllowed) }
            if has("audio") && !has("video") || text.range(of: #"codec (pcm|dts|truehd|vorbis|wma|flac|opus|adpcm)"#, options: .regularExpression) != nil { return Issue(.audioNotAllowed) }
            return Issue(.codecNotAllowed)
        }
        if has("subtitle encoding currently only possible", "subtitle codec", "text to bitmap or bitmap to text") { return Issue(.subtitleNotAllowed) }
        if has("width not divisible by 2", "height not divisible by 2", "invalid too big or non positive size", "picture size") { return Issue(.badSize) }
        if has("moov atom not found", "invalid data found when processing input", "end of file") && !has("frame=") { return Issue(.unreadable) }
        if has("no such file or directory") { return Issue(.fileMissing) }
        if has("does not contain any stream", "matches no streams", "nothing was written into output file") { return Issue(.outputEmpty) }
        return Issue(status > 128 || status < 0 ? .crashed : .unknown, detail: log.last { !$0.isEmpty } ?? "")
    }
}
