import CoreGraphics
import Foundation
import Testing
@testable import RecodenCore

@Suite struct ParsingTests {
    @Test func progress() {
        var parser = ProgressParser(), updates: [ProgressUpdate] = []
        for line in ["frame=51", "fps=32.17", "total_size=70427", "out_time_us=1960000", "speed=1.24x", "progress=continue", "out_time_us=N/A", "speed=N/A", "progress=end"] { if let update = parser.feed(line) { updates.append(update) } }
        #expect(updates.count == 2)
        #expect(updates[0].seconds == 1.96 && updates[0].fps == 32.17 && updates[0].speed == 1.24 && updates[0].bytes == 70427 && !updates[0].isEnd)
        #expect(updates[1].seconds == nil && updates[1].isEnd)
    }

    @Test func capabilityLists() {
        let names = EngineCapabilities.names(in: "Encoders:\n V..... = Video\n ------\n V....D libx264              H.264\n A....D aac   AAC\n")
        #expect(names == ["libx264", "aac"])
        #expect(EngineCapabilities.names(in: "  E  mov             QuickTime\n  E  mp4  MP4") == ["mov", "mp4"])
        #expect(EngineCapabilities.plainNames(in: "Hardware acceleration methods:\nvideotoolbox\n\n") == ["videotoolbox"])
        #expect(EngineCapabilities.version(in: "ffmpeg version 9.1 Copyright") == "9.1")
    }

    @Test func probeOutput() throws {
        let json = #"{"streams":[{"index":0,"codec_name":"hevc","codec_type":"video","width":3840,"height":2160,"avg_frame_rate":"30000/1001","color_transfer":"smpte2084","pix_fmt":"yuv420p10le","side_data_list":[{"rotation":-90}]},{"index":1,"codec_name":"mjpeg","codec_type":"video","disposition":{"attached_pic":1}},{"index":2,"codec_name":"aac","codec_type":"audio","channels":2,"sample_rate":"48000","tags":{"language":"und"}}],"format":{"duration":"12.5","size":"100","tags":{"Title":"X"}},"chapters":[{"start_time":"0.0","end_time":"5.0","tags":{"title":"A"}}]}"#
        let media = try MediaInfo(json: Data(json.utf8))
        #expect(media.video?.index == 0 && media.cover?.index == 1 && media.audio.count == 1)
        #expect(media.displaySize == CGSize(width: 2160, height: 3840))
        #expect(media.video?.isHDR == true && media.video?.isTenBit == true)
        #expect(media.tags["title"] == "X" && media.chapters.count == 1 && media.audio[0].language == nil)
    }

    @Test func cueSheet() {
        let list = SegmentList.cue("PERFORMER \"Band\"\nTITLE \"Album\"\nFILE \"a b.flac\" WAVE\n  TRACK 01 AUDIO\n    TITLE \"One\"\n    INDEX 01 00:00:00\n  TRACK 02 AUDIO\n    TITLE \"Two\"\n    PERFORMER \"Guest\"\n    INDEX 00 03:58:00\n    INDEX 01 04:00:37\n")
        #expect(list.album == "Album" && list.file == "a b.flac" && list.segments.count == 2)
        #expect(list.segments[0].end == list.segments[1].start && list.segments[0].artist == "Band")
        #expect(abs(list.segments[1].start - (240 + 37.0 / 75)) < 0.0001 && list.segments[1].end == nil && list.segments[1].artist == "Guest")
    }

    @Test func editLists() {
        #expect(SegmentList.edl("0.0 10.5 0\n20 30 0\n", fps: 25) == [Segment(start: 0, end: 10.5), Segment(start: 20, end: 30)])
        let cmx = SegmentList.edl("TITLE: X\n001  AX  V  C  01:00:10:00 01:00:20:12 01:00:00:00 01:00:10:12\n* FROM CLIP NAME: Opening\n", fps: 25)
        #expect(cmx.count == 1 && cmx[0].start == 10 && abs(cmx[0].end! - 20.48) < 0.001 && cmx[0].title == "Opening")
    }

    @Test func chapterJSON() {
        let a = SegmentList.json(Data(#"{"chapters":[{"start_time":"0.0","end_time":"5.0","tags":{"title":"A"},"time_base":"1/1000","start":0,"end":5000},{"start_time":5,"title":"B"}]}"#.utf8))
        #expect(a == [Segment(start: 0, end: 5, title: "A"), Segment(start: 5, title: "B")])
        #expect(SegmentList.json(Data(#"[{"start":"1:30","title":"X"}]"#.utf8)) == [Segment(start: 90, title: "X")])
    }

    @Test func subtitleNames() {
        #expect(SubtitleFinder.suffix(of: "Film.srt", after: "film") == "")
        #expect(SubtitleFinder.suffix(of: "film.zh-Hans.ass", after: "film") == "zh-hans")
        #expect(SubtitleFinder.suffix(of: "film-2.srt", after: "film") == nil)
        #expect(SubtitleFinder.suffix(of: "film.txt", after: "film") == nil)
        #expect(SubtitleFinder.code(for: "zh-Hans") == "chi" && SubtitleFinder.code(for: "eng") == "eng" && SubtitleFinder.code(for: "forced") == nil)
    }

    @Test func subtitleEncodings() {
        let text = "1\n00:00:01,000 --> 00:00:02,000\n今天天气很好，我们一起去海边散步吧。\n"
        #expect(SubtitleFinder.decode(Data(text.utf8), fallback: .utf8) == text)
        #expect(SubtitleFinder.decode(text.data(using: TextEncoding.gb18030.encoding)!, fallback: .gb18030) == text)
        #expect(SubtitleFinder.decode(text.data(using: TextEncoding.gb18030.encoding)!, fallback: .utf8) == text)
        #expect(SubtitleFinder.decode(Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!, fallback: .utf8) == text)
        #expect(SubtitleFinder.detect("今天天气很好，我们一起去海边散步吧。明天见，朋友们。") == "chi")
    }

    @Test func diagnosis() {
        func code(_ line: String) -> RecodenCore.Issue.Code { RecodenCore.Issue.diagnose([line], status: 1).code }
        #expect(RecodenCore.Issue.diagnose(["[vost#0:0] Unknown encoder 'libwebp'"], status: 8) == RecodenCore.Issue(.encoderMissing, detail: "libwebp"))
        #expect(code("av_interleaved_write_frame(): No space left on device") == .diskFull)
        #expect(code("[mov] moov atom not found") == .unreadable)
        #expect(code("Only VP8 or VP9 or AV1 video and Vorbis or Opus audio and WebVTT subtitles are supported for WebM.") == .codecNotAllowed)
        #expect(code("Could not find tag for codec pcm_s16le in stream #1") == .audioNotAllowed)
        #expect(code("something else") == .unknown)
    }

    @Test func externalAddresses() {
        let request = ExternalRequest(URL(string: "recoden://add?path=/Users/a/My%20Film%2B1.mkv&preset=hevc&start=0")!)
        #expect(request?.files.first?.filePath == "/Users/a/My Film+1.mkv" && request?.preset == "hevc" && request?.starts == false)
        #expect(ExternalRequest(URL(string: "recoden://add?path=https://example.com/x")!)?.files.isEmpty == true)
        #expect(ExternalRequest(URL(string: "recoden://add?path=file://server/x.mp4")!)?.files.isEmpty == true)
        #expect(ExternalRequest(URL(string: "https://add?path=/x")!) == nil)
        let sent = ExternalRequest(files: [URL(filePath: "/tmp/a+b & c=电影.mp4")], preset: "gif", starts: false)
        #expect(ExternalRequest(sent.url) == sent)
    }
}
