import Foundation

public enum WorkshopTool: String, Codable, CaseIterable, Identifiable, Sendable {
    case pdfFilter, audioToVideo, colorReplace, fileCutter, hls, ipCamera, webOptimize, metadata, multiPreset
    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .pdfFilter: "doc.richtext"
        case .audioToVideo: "waveform.badge.plus"
        case .colorReplace: "eyedropper.halffull"
        case .fileCutter: "scissors"
        case .hls: "square.stack.3d.up"
        case .ipCamera: "web.camera"
        case .webOptimize: "bolt.horizontal"
        case .metadata: "tag"
        case .multiPreset: "square.on.square.dashed"
        }
    }

    public var fileExtensions: Set<String> {
        switch self {
        case .pdfFilter: ["pdf"]
        case .audioToVideo: FileTypes.audio
        case .colorReplace: FileTypes.video.union(FileTypes.image)
        case .fileCutter: FileTypes.video.union(FileTypes.audio)
        case .hls: FileTypes.video
        case .ipCamera: ["264", "h264", "265", "h265", "hevc", "avc", "bin", "dat", "raw"]
        case .webOptimize: ["mp4", "m4v", "mov", "m4a", "m4b"]
        case .metadata: ["mp4", "m4v", "m4a", "m4b", "mp3"]
        case .multiPreset: FileTypes.video.union(FileTypes.audio).union(FileTypes.image)
        }
    }
}

public struct PDFFilterOptions: Codable, Hashable, Sendable {
    public enum Filter: String, Codable, CaseIterable, Sendable { case compress, gray, sepia, blackAndWhite }
    public var filter = Filter.compress
    /// The resolution pictures are reduced to. Text and lines stay sharp at any size.
    public var dpi = 150
    public var quality = 65
    /// Also reduce pictures when changing colors.
    public var compressesToo = false
    public init() {}
}

public struct AudioToVideoOptions: Codable, Hashable, Sendable {
    /// Nil: the cover inside the audio file, or a plain background.
    public var image: URL?
    public var container = Container.mp4
    public var size = PixelSize(1920, 1080)
    public var showsWaveform = false
    public init() {}
}

public struct ColorReplaceOptions: Codable, Hashable, Sendable {
    public var from: UInt32 = 0x00B140
    public var to: UInt32 = 0x2B5B84
    /// 0 to 100.
    public var tolerance = 20.0
    public var smoothness = 10.0
    public init() {}
}

public struct CutterOptions: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case copy, precise }
    public var mode = Mode.copy
    public var numbersFiles = true
    /// A cue sheet, edit list or chapter file. Nil: the chapters in the file itself.
    public var list: URL?
    public init() {}
}

public struct HLSOptions: Codable, Hashable, Sendable {
    public static let ladder = [2160, 1080, 720, 480, 360]
    public var heights: Set<Int> = [1080, 720, 480]
    public var segmentSeconds = 6
    public init() {}

    /// Kilobits per second for a rung.
    public static func kilobits(_ height: Int) -> Int { switch height { case 1441...: 14_000; case 1081...1440: 9000; case 721...1080: 5000; case 481...720: 2800; case 361...480: 1400; default: 800 } }

    /// The rungs to make for a source, highest first. Nothing is enlarged.
    public func rungs(sourceHeight: Int) -> [Int] {
        let fitting = heights.filter { $0 <= sourceHeight }.sorted(by: >)
        return fitting.isEmpty ? [max(2, sourceHeight & ~1)] : fitting
    }
}

public struct IPCameraOptions: Codable, Hashable, Sendable {
    /// Nil: read it from the stream.
    public var fps: Double?
    public init() {}
}

public struct MetadataOptions: Codable, Hashable, Sendable {
    public enum Field: String, Codable, CaseIterable, Sendable {
        case title, artist, album, date, genre, comment
    }
    public var fields: [String: String] = [:]
    public var cover: URL?
    public var removesCover = false
    public var replacesOriginal = false
    public init() {}
}

public enum ToolRequest: Codable, Hashable, Sendable {
    case pdfFilter(PDFFilterOptions)
    case audioToVideo(AudioToVideoOptions)
    case colorReplace(ColorReplaceOptions)
    case fileCutter(CutterOptions)
    case hls(HLSOptions)
    case ipCamera(IPCameraOptions)
    case webOptimize
    case metadata(MetadataOptions)

    public var tool: WorkshopTool {
        switch self {
        case .pdfFilter: .pdfFilter
        case .audioToVideo: .audioToVideo
        case .colorReplace: .colorReplace
        case .fileCutter: .fileCutter
        case .hls: .hls
        case .ipCamera: .ipCamera
        case .webOptimize: .webOptimize
        case .metadata: .metadata
        }
    }
    /// Quartz and Core Image do these without FFmpeg.
    public func needsEngine(for source: URL) -> Bool {
        switch self {
        case .pdfFilter: false
        case .colorReplace: FileTypes.kind(of: source) != .image
        default: true
        }
    }
}
