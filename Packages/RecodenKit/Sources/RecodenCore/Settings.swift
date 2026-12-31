import Foundation
import Observation

public struct Settings: Codable, Equatable, Sendable {
    public enum DisplayMode: String, Codable, CaseIterable, Sendable { case grid, list }
    public enum DVDStandard: String, Codable, CaseIterable, Sendable { case ntsc, pal }
    public enum CPUUsage: String, Codable, CaseIterable, Sendable { case low, medium, high, unlimited }
    public enum Destination: String, Codable, CaseIterable, Sendable { case sameFolder, custom, ask }
    public enum MediaKindTag: String, Codable, CaseIterable, Sendable { case homeVideo, movie, tvShow, music, podcast, audiobook }

    public struct General: Codable, Equatable, Sendable {
        public var displayMode = DisplayMode.grid
        public var appearance = AppAppearance.system
        public var language = AppLanguage.system
        public var reducesTransparency = false
        public var showsMenuBar = false
        public var dvdStandard = DVDStandard.ntsc
        public var hasFinishedOnboarding = false
    }
    public struct Finished: Codable, Equatable, Sendable {
        public var playsSound = true
        public var quits = false
        public var sleeps = false
        public var bouncesDock = true
        public var clearsList = false
        public var notifies = true
    }
    public struct Performance: Codable, Equatable, Sendable {
        public var cpu = CPUUsage.medium
        public var prefersHardware = true
        public var preventsSleep = true
    }
    public struct Output: Codable, Equatable, Sendable {
        public var destination = Destination.sameFolder
        public var folder = "~/Movies/Recoden"
        public var includesPresetName = false
    }
    public struct Subtitles: Codable, Equatable, Sendable {
        public var detectsFiles = true
        public var detectsLanguage = true
        public var encoding = TextEncoding.utf8
        /// An ISO 639-2 code, or empty.
        public var language = ""
    }
    public struct AppleMedia: Codable, Equatable, Sendable {
        public var isEnabled = false
        /// Empty: the library itself.
        public var playlist = ""
        public var removesFile = false
        public var kind = MediaKindTag.homeVideo
        public var genre = ""
    }
    public struct History: Codable, Equatable, Sendable {
        public var maxItems = 500
        /// 0: no limit.
        public var maxDays = 0
    }
    public struct Workshop: Codable, Equatable, Sendable {
        public var disabled: Set<WorkshopTool> = []
        public var pdf = PDFFilterOptions()
        public var cutter = CutterOptions()
        public var ipCamera = IPCameraOptions()
    }
    public struct Engine: Codable, Equatable, Sendable {
        public var ffmpegPath = ""
        public var ffprobePath = ""
    }
    public struct Advanced: Codable, Equatable, Sendable {
        public var recursesFolders = true
        public var keepsSubfolders = true
        public var trashesOriginal = false
        public var trashesSubtitles = false
        public var startsWorkshop = true
        public var startsExternal = true
        public var hidesThumbnails = false
        public var keepsCreationDate = false
        public var keepsModificationDate = false
        public var makesCoverFromVideo = true
    }
    public struct Updates: Codable, Equatable, Sendable {
        /// Off until the user agrees: it is a network request.
        public var checks = false
        public var downloads = false
        public var lastCheck: Date?
    }

    public var general = General()
    public var finished = Finished()
    public var performance = Performance()
    public var output = Output()
    public var subtitles = Subtitles()
    public var appleMedia = AppleMedia()
    public var history = History()
    public var workshop = Workshop()
    public var engine = Engine()
    public var advanced = Advanced()
    public var updates = Updates()
    /// The preset last used for each kind of file.
    public var lastPreset: [String: String] = ["video": "h264", "audio": "aac", "image": "jpeg"]
    public init() {}

    /// Reads stored settings over the defaults, so that a file from an older version stays valid.
    public init(stored data: Data) {
        self.init()
        guard let defaults = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? [String: Any],
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var accepted = defaults
        // One section at a time: a value that cannot be read costs its own section only.
        for (key, value) in stored where defaults[key] != nil {
            var trial = accepted
            if let section = defaults[key] as? [String: Any], let changes = value as? [String: Any] { trial[key] = section.merging(changes) { $1 } } else { trial[key] = value }
            if let data = try? JSONSerialization.data(withJSONObject: trial), (try? JSONDecoder().decode(Settings.self, from: data)) != nil { accepted = trial }
        }
        if let data = try? JSONSerialization.data(withJSONObject: accepted), let value = try? JSONDecoder().decode(Settings.self, from: data) { self = value }
    }
}

extension Settings.CPUUsage {
    public var concurrentJobs: Int { switch self { case .low: 1; case .medium: 2; case .high: 3; case .unlimited: 4 } }
    /// Nil leaves the number of threads to FFmpeg.
    public func threads(cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> Int? {
        switch self {
        case .low: max(1, cores / 4)
        case .medium: max(2, cores / 2)
        case .high, .unlimited: nil
        }
    }
    public var qualityOfService: QualityOfService { switch self { case .low: .background; case .medium: .utility; case .high, .unlimited: .userInitiated } }
}

extension Settings.MediaKindTag {
    /// The value of the MP4 `stik` atom, which FFmpeg writes from `media_type`.
    public var stik: Int { switch self { case .homeVideo: 0; case .music: 1; case .audiobook: 2; case .movie: 9; case .tvShow: 10; case .podcast: 21 } }
}

@MainActor @Observable
public final class SettingsStore {
    public var value: Settings {
        didSet {
            guard value != oldValue else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: "settings") }
            observers.forEach { $0(oldValue, value) }
        }
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observers: [(Settings, Settings) -> Void] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = defaults.data(forKey: "settings").map(Settings.init(stored:)) ?? Settings()
    }
    public func onChange(_ action: @escaping (Settings, Settings) -> Void) { observers.append(action) }
}
