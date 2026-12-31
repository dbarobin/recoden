import Foundation

/// A piece of a longer recording. `end` is nil for the last one.
public struct Segment: Hashable, Sendable, Codable {
    public var start: Double
    public var end: Double?
    public var title: String?
    public var artist: String?
    public init(start: Double, end: Double? = nil, title: String? = nil, artist: String? = nil) { self.start = start; self.end = end; self.title = title; self.artist = artist }
}

public struct SegmentList: Hashable, Sendable {
    public var segments: [Segment]
    public var album: String?
    /// The recording a cue sheet names.
    public var file: String?

    public enum Failure: Error { case unreadable, empty }

    public static func load(_ url: URL, encoding: TextEncoding, fps: Double) throws -> SegmentList {
        guard let data = try? Data(contentsOf: url), data.count < 20_000_000 else { throw Failure.unreadable }
        guard let text = SubtitleFinder.decode(data, fallback: encoding) else { throw Failure.unreadable }
        let list: SegmentList = switch url.pathExtension.lowercased() {
        case "cue": cue(text)
        case "edl": SegmentList(segments: edl(text, fps: fps))
        default: SegmentList(segments: json(Data(text.utf8)))
        }
        guard !list.segments.isEmpty else { throw Failure.empty }
        return list
    }

    public init(segments: [Segment], album: String? = nil, file: String? = nil) { self.segments = segments; self.album = album; self.file = file }

    /// TRACK, TITLE, PERFORMER and INDEX 01. Times are minutes:seconds:frames, 75 frames a second.
    public static func cue(_ text: String) -> SegmentList {
        var result = SegmentList(segments: [])
        var albumArtist: String?
        var current: Segment?
        func close() { if let segment = current, segment.start >= 0 { result.segments.append(segment) }; current = nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            let word = line.prefix { !$0.isWhitespace }.uppercased()
            let rest = line.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            switch word {
            case "FILE":
                // A sheet with one file per track is already cut.
                if result.file == nil { result.file = quoted(rest) } else { close(); return finish(result) }
            case "TRACK": close(); current = Segment(start: -1, artist: albumArtist)
            case "TITLE": if current == nil { result.album = quoted(rest) } else { current?.title = quoted(rest) }
            case "PERFORMER": if current == nil { albumArtist = quoted(rest) } else { current?.artist = quoted(rest) }
            case "INDEX":
                let parts = rest.split(whereSeparator: \.isWhitespace)
                if parts.count == 2, parts[0] == "01", let time = clock(String(parts[1]), fps: 75) { current?.start = time }
            default: break
            }
        }
        close()
        return finish(result)
    }

    private static func finish(_ list: SegmentList) -> SegmentList { var list = list; list.segments = chained(list.segments); return list }

    private static func quoted(_ text: String) -> String? {
        if text.hasPrefix("\""), let end = text.dropFirst().firstIndex(of: "\"") { return String(text[text.index(after: text.startIndex)..<end]) }
        return text.isEmpty ? nil : String(text.split(separator: " ").first ?? "")
    }

    /// `start end` in seconds, as players use, or CMX 3600 with source time codes. Every line is a piece to keep.
    public static func edl(_ text: String, fps: Double) -> [Segment] {
        var result: [Segment] = []
        var origin: Double?
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if words.first == "*", let name = line.range(of: "FROM CLIP NAME:") { if !result.isEmpty { result[result.count - 1].title = line[name.upperBound...].trimmingCharacters(in: .whitespaces) }; continue }
            if words.count >= 2, let start = Double(words[0]), let end = Double(words[1]), end > start, !words.dropFirst(2).contains(where: { $0.contains(":") }) { result.append(Segment(start: start, end: end)); continue }
            let times = words.filter { $0.split(whereSeparator: { $0 == ":" || $0 == ";" }).count == 4 }
            if words.count >= 8, times.count >= 4, Int(words[0]) != nil, let start = clock(times[0], fps: fps), let end = clock(times[1], fps: fps), end > start {
                // Time codes often begin at one hour.
                let zero = origin ?? (start >= 3600 ? 3600 : 0)
                origin = zero
                result.append(Segment(start: max(0, start - zero), end: end - zero))
            }
        }
        return result
    }

    /// Chapters as ffprobe and yt-dlp write them, or a plain list with a start and a title.
    public static func json(_ data: Data) -> [Segment] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let list = root as? [[String: Any]] ?? (root as? [String: Any]).flatMap { $0["chapters"] ?? $0["segments"] ?? $0["Chapters"] } as? [[String: Any]] ?? []
        func time(_ entry: [String: Any], _ keys: [String]) -> Double? {
            for key in keys {
                if let number = entry[key] as? NSNumber, key != "start" && key != "end" || entry["time_base"] == nil { return number.doubleValue }
                if let text = entry[key] as? String { if let number = Double(text) { return number }; if let value = seconds(text) { return value } }
            }
            return nil
        }
        return chained(list.compactMap { entry in
            guard let start = time(entry, ["start_time", "startTime", "start", "time"]), start >= 0 else { return nil }
            let end = time(entry, ["end_time", "endTime", "end"]).flatMap { $0 > start ? $0 : nil }
            return Segment(start: start, end: end, title: entry["title"] as? String ?? entry["name"] as? String ?? (entry["tags"] as? [String: Any])?["title"] as? String)
        })
    }

    public static func chapters(_ chapters: [MediaInfo.Chapter]) -> [Segment] { chapters.map { Segment(start: $0.start, end: $0.end, title: $0.title) } }

    /// Sorts, and ends each piece where the next begins if it has no end.
    private static func chained(_ segments: [Segment]) -> [Segment] {
        var result = segments.sorted { $0.start < $1.start }
        for index in result.indices.dropLast() where result[index].end == nil { result[index].end = result[index + 1].start }
        return result.filter { $0.end == nil || $0.end! > $0.start }
    }

    /// 01:02:03.5 or 2:03
    static func seconds(_ text: String) -> Double? {
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// mm:ss:ff or hh:mm:ss:ff
    static func clock(_ text: String, fps: Double) -> Double? {
        let parts = text.split(whereSeparator: { $0 == ":" || $0 == ";" }).map { Double($0) }
        guard parts.count >= 3, !parts.contains(nil), fps > 0 else { return nil }
        let values = parts.compactMap { $0 }
        return values.dropLast().reduce(0) { $0 * 60 + $1 } + values.last! / fps
    }
}
