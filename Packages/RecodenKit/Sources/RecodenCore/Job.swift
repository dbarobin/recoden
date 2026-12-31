import Foundation

public enum JobStatus: String, Codable, CaseIterable, Sendable {
    case waiting, running, paused, completed, failed, cancelled
    public var isActive: Bool { self == .running || self == .paused }
    public var isFinished: Bool { self == .completed || self == .failed || self == .cancelled }
}

public enum JobAction: Codable, Hashable, Sendable {
    /// A copy, so that editing the preset does not change what is in the list.
    case convert(Preset)
    case tool(ToolRequest)
}

public enum JobOrigin: String, Codable, Sendable { case user, workshop, external }

public struct Job: Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var source: URL
    public var action: JobAction
    public var origin: JobOrigin
    public var kind: MediaKind
    public var status = JobStatus.waiting
    /// Waiting jobs run only after Start, or if they came from a source that starts by itself.
    public var isReady = false

    public var media: MediaInfo?
    public var sourceBytes: Int64 = 0
    public var sidecars: [Sidecar] = []
    /// The folder below the one that was dropped.
    public var relativeFolder = ""
    /// Set by a group, or by "Ask each time". Nil: where Settings says.
    public var folder: URL?
    public var suffix = ""
    public var followUp = CustomGroup.FollowUp.none
    public var groupName: String?

    public var fraction: Double?
    public var fps: Double?
    public var speed: Double?
    public var remaining: Double?
    public var outputBytes: Int64?
    public var outputs: [URL] = []
    public var startedAt: Date?
    public var finishedAt: Date?
    public var usedHardware = false
    /// Something worth knowing that did not stop the job.
    public var note: String?
    public var issue: Issue?
    public var commands: [[String]] = []
    public var log: [String] = []

    public var encodesAllAudio = false
    public var avoidsHardware = false
    public var ignoresSubtitles = false

    public init(source: URL, action: JobAction, origin: JobOrigin, kind: MediaKind) {
        self.source = source; self.action = action; self.origin = origin; self.kind = kind
        sourceBytes = source.fileSize
    }

    public var preset: Preset? { if case .convert(let preset) = action { preset } else { nil } }
    public var tool: ToolRequest? { if case .tool(let tool) = action { tool } else { nil } }
    /// Tools without a duration, and everything before the first report.
    public var isIndeterminate: Bool { status == .running && fraction == nil }
    public var duration: Double? { startedAt.flatMap { start in finishedAt.map { $0.timeIntervalSince(start) } } }

    public mutating func reset() {
        status = .waiting; issue = nil; fraction = nil; fps = nil; speed = nil; remaining = nil; outputBytes = nil; outputs = []
        startedAt = nil; finishedAt = nil; log = []; commands = []; note = nil; usedHardware = false
    }

    /// For the diagnostics panel. Quoted for a terminal, but Recoden itself never uses this text.
    public var commandText: String { commands.map { $0.map(Self.quoted).joined(separator: " ") }.joined(separator: "\n\n") }
    public static func quoted(_ text: String) -> String {
        text.range(of: #"^[A-Za-z0-9_@%+=:,./-]+$"#, options: .regularExpression) != nil ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
