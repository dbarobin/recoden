import AppKit
import Observation
import RecodenCore
import RecodenEngine
import SwiftUI

public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case general, appleMedia, history, presets, workshop, groups, engines, privacy, advanced, updates, debug, donation, about
    public var id: String { rawValue }
    @MainActor var title: String { tr("settings.\(rawValue)") }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appleMedia: "music.note.tv"
        case .history: "clock.arrow.circlepath"
        case .presets: "slider.horizontal.3"
        case .workshop: "hammer"
        case .groups: "square.stack"
        case .engines: "cpu"
        case .privacy: "hand.raised"
        case .advanced: "wrench.adjustable"
        case .updates: "arrow.down.circle"
        case .debug: "stethoscope"
        case .donation: "cup.and.saucer"
        case .about: "info.circle"
        }
    }
    var color: Color {
        switch self {
        case .general, .privacy, .about: Theme.brand
        case .appleMedia, .groups, .updates: Theme.success
        case .history, .workshop, .engines: Theme.active
        case .presets, .debug: Theme.image
        case .advanced: Theme.document
        case .donation: Theme.amberInk
        }
    }
    static let sections: [(String, [SettingsPage])] = [("section.app", [.general, .appleMedia, .history]), ("section.convert", [.presets, .workshop, .groups]), ("section.system", [.engines, .privacy, .advanced, .updates, .debug]), ("section.recoden", [.donation, .about])]
}

enum Sheet: Identifiable, Equatable {
    case onboarding, tool(WorkshopTool, [URL]), diagnostics(UUID), sleep, guide
    var id: String {
        switch self {
        case .onboarding: "onboarding"
        case .tool(let tool, _): "tool-\(tool.rawValue)"
        case .diagnostics(let id): "job-\(id)"
        case .sleep: "sleep"
        case .guide: "guide"
        }
    }
}

struct Toast: Equatable, Identifiable { let id = UUID(); let text: String, symbol: String, isWarning: Bool }

enum PresetFilter: String, CaseIterable { case all, video, audio, image, groups }

/// What the preset menu can hold.
enum Target: Identifiable, Hashable {
    case preset(Preset), group(CustomGroup)
    var id: String { switch self { case .preset(let preset): preset.id; case .group(let group): group.id } }
    @MainActor var title: String { switch self { case .preset(let preset): name(of: preset); case .group(let group): group.name } }
    var symbol: String { switch self { case .preset(let preset): preset.kind.media.symbol; case .group: "square.stack" } }
    var color: Color { switch self { case .preset(let preset): preset.kind.media.color; case .group: Theme.brand } }
}

@MainActor @Observable
public final class AppModel {
    public let settings: SettingsStore
    public let center: ConversionCenter
    let support: SupportFolder
    let updates = UpdateChecker()

    public private(set) var library: Library
    var selection: Set<UUID> = []
    var filter = PresetFilter.all
    var sheet: Sheet?
    var showsWorkshop = false
    var toast: Toast?
    var settingsPage = SettingsPage.general
    var settingsSearch = ""
    /// The row a search result led to.
    var highlighted: String?
    var selectedPreset: String?
    var selectedGroup: String?
    private(set) var thumbnails: [URL: NSImage] = [:]
    /// Progress of installing FFmpeg. Nil: not installing.
    private(set) var installation: Double?
    private(set) var installsWithBrew = false
    var installationError: String?
    var importFailed = false

    @ObservationIgnored var openMain: () -> Void = {}
    @ObservationIgnored var openSettings: (SettingsPage) -> Void = { _ in }
    @ObservationIgnored var openHistory: () -> Void = {}
    @ObservationIgnored var preview: ([URL]) -> Void = { _ in }
    @ObservationIgnored private var requested: Set<URL> = []
    @ObservationIgnored private let savesLibrary: Bool

    public init(settings: SettingsStore, center: ConversionCenter, support: SupportFolder, savesLibrary: Bool = true) {
        self.settings = settings; self.center = center; self.support = support; self.savesLibrary = savesLibrary
        library = savesLibrary ? Library.load(support.library) : Library()
        center.presetName = { name(of: $0) }
    }

    func show(_ text: String, symbol: String = "checkmark", isWarning: Bool = false) {
        let new = Toast(text: text, symbol: symbol, isWarning: isWarning)
        withAnimation(Theme.spring) { toast = new }
        Task { try? await Task.sleep(for: .seconds(isWarning ? 6 : 3)); if toast == new { withAnimation(Theme.spring) { toast = nil } } }
    }

    func applyAppearance() {
        NSApp.appearance = switch settings.value.general.appearance { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
    }

    // MARK: Presets

    func edit(_ change: (inout Library) -> Void) {
        change(&library)
        if savesLibrary { do { try library.save(support.library) } catch { show(tr("toast.notSaved"), symbol: "externaldrive.badge.exclamationmark", isWarning: true) } }
    }

    var targets: [Target] {
        let presets = library.presets.filter(\.isEnabled).filter { filter == .all || $0.kind.rawValue == filter.rawValue }.map(Target.preset)
        return (filter == .all || filter == .groups ? library.groups.filter { !$0.presetIDs.isEmpty }.map(Target.group) : []) + (filter == .groups ? [] : presets)
    }
    func target(_ id: String?) -> Target? {
        if let preset = library.presets.first(where: { $0.id == id && $0.isEnabled }) { return .preset(preset) }
        return library.groups.first { $0.id == id && !$0.presetIDs.isEmpty }.map(Target.group)
    }
    var active: Target? { target(settings.value.lastPreset["active"]) ?? library.presets.first(where: \.isEnabled).map(Target.preset) }

    func presets(of target: Target) -> [Preset] { switch target { case .preset(let preset): [preset]; case .group(let group): group.presetIDs.compactMap { library.preset($0) } } }

    /// Makes a target current and gives it to every waiting file it fits.
    func choose(_ target: Target) {
        settings.value.lastPreset["active"] = target.id
        guard case .preset(let preset) = target else { return }
        settings.value.lastPreset[preset.kind.rawValue] = preset.id
        for job in center.jobs where job.status == .waiting && job.preset != nil && job.groupName == nil { center.setPreset(preset, for: job.id) }
    }

    private func target(for kind: MediaKind) -> Target? {
        if let active, presets(of: active).contains(where: { $0.accepts(kind) }) { return active }
        if let last = target(settings.value.lastPreset[kind.rawValue]), presets(of: last).contains(where: { $0.accepts(kind) }) { return last }
        return library.presets.first { $0.isEnabled && $0.accepts(kind) }.map(Target.preset)
    }

    func missing(_ preset: Preset) -> [MissingPiece] { center.engineState == .checking ? [] : preset.missing(in: center.engine?.capabilities, hasSubtitles: true) }

    // MARK: Taking files

    /// Files, folders and lists, from a drop, a panel, Finder or another app.
    public func accept(_ urls: [URL], origin: JobOrigin = .user, preset: String? = nil, starts: Bool = true) {
        var files: [(URL, String)] = []
        for url in urls {
            if url.isFolder { files += Self.files(in: url, recursive: settings.value.advanced.recursesFolders).map { ($0, Naming.relativeFolder(of: $0, in: url)) } } else { files.append((url, "")) }
        }
        let chosen = preset.flatMap { wanted in target(wanted) ?? library.presets.first { name(of: $0).localizedCaseInsensitiveCompare(wanted) == .orderedSame || $0.id == wanted }.map(Target.preset) ?? library.groups.first { $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame }.map(Target.group) }
        if preset != nil, chosen == nil { show(tr("toast.noSuchPreset", preset!), symbol: "slider.horizontal.3", isWarning: true) }

        var jobs: [Job] = [], ignored = 0
        for (file, relative) in files {
            var new: [Job] = []
            if FileTypes.segments.contains(file.pathExtension.lowercased()) {
                guard let recording = recording(for: file) else { show(tr("toast.noRecording", file.lastPathComponent), symbol: "scissors", isWarning: true); continue }
                var options = settings.value.workshop.cutter
                options.list = file
                new = [Job(source: recording, action: .tool(.fileCutter(options)), origin: origin, kind: FileTypes.kind(of: recording) ?? .audio)]
            } else if let kind = FileTypes.kind(of: file) {
                if kind == .document { new = [Job(source: file, action: .tool(.pdfFilter(settings.value.workshop.pdf)), origin: origin, kind: .document)] }
                else if let target = chosen.flatMap({ chosen in presets(of: chosen).contains { $0.accepts(kind) } ? chosen : nil }) ?? target(for: kind) { new = self.jobs(for: file, kind, target, origin) }
            }
            // Subtitles in a folder belong to the films next to them.
            if new.isEmpty, !FileTypes.subtitle.contains(file.pathExtension.lowercased()) { ignored += 1 }
            jobs += new.map { var job = $0; job.relativeFolder = relative; return job }
        }
        guard !jobs.isEmpty else { if !files.isEmpty || !urls.isEmpty { show(tr("toast.nothingToConvert"), symbol: "questionmark.folder", isWarning: true) }; return }
        if ignored > 0 { show(tr("toast.ignored", ignored), symbol: "questionmark.folder", isWarning: true) }
        add(jobs, starts: origin == .external ? starts && settings.value.advanced.startsExternal : false)
    }

    private func jobs(for file: URL, _ kind: MediaKind, _ target: Target, _ origin: JobOrigin) -> [Job] {
        presets(of: target).filter { $0.accepts(kind) }.map { preset in
            var job = Job(source: file, action: .convert(preset), origin: origin, kind: kind)
            if case .group(let group) = target {
                job.groupName = group.name
                job.suffix = group.suffix
                job.followUp = group.followUp
                if !group.folder.isEmpty { job.folder = URL(filePath: group.folder.expandedPath) }
            }
            return job
        }
    }

    func add(_ jobs: [Job], starts: Bool) {
        var jobs = jobs
        // Another app must not be held up by a question.
        if settings.value.output.destination == .ask, jobs.contains(where: { $0.folder == nil && $0.origin != .external }) {
            guard let folder = Panels.folder(startingAt: jobs[0].source.deletingLastPathComponent().filePath) else { return }
            for index in jobs.indices where jobs[index].folder == nil { jobs[index].folder = URL(filePath: folder.expandedPath) }
        }
        withAnimation(Theme.spring) { center.add(jobs, starts: starts) }
        for job in jobs { requestThumbnail(job.source, job.kind) }
    }

    /// Several presets for each file, from the workshop.
    func addMulti(_ files: [URL], _ presets: [Preset]) {
        let jobs = files.flatMap { file in FileTypes.kind(of: file).map { kind in presets.filter { $0.accepts(kind) }.map { Job(source: file, action: .convert($0), origin: .workshop, kind: kind) } } ?? [] }
        guard !jobs.isEmpty else { return show(tr("toast.nothingToConvert"), symbol: "questionmark.folder", isWarning: true) }
        add(jobs, starts: settings.value.advanced.startsWorkshop)
    }

    func addTool(_ files: [URL], _ request: ToolRequest) {
        add(files.map { Job(source: $0, action: .tool(request), origin: .workshop, kind: FileTypes.kind(of: $0) ?? .video) }, starts: settings.value.advanced.startsWorkshop)
    }

    static func files(in folder: URL, recursive: Bool) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = recursive ? [.skipsHiddenFiles, .skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: options)?.compactMap { $0 as? URL } ?? []
        return found.filter { FileTypes.kind(of: $0) != nil || FileTypes.segments.contains($0.pathExtension.lowercased()) }.sorted { $0.filePath.localizedStandardCompare($1.filePath) == .orderedAscending }
    }

    /// The recording a cue sheet or edit list is about: the file it names, or one with the same name.
    func recording(for list: URL) -> URL? {
        let folder = list.deletingLastPathComponent(), stem = list.deletingPathExtension().lastPathComponent
        if let named = (try? SegmentList.load(list, encoding: settings.value.subtitles.encoding, fps: 25))?.file {
            let file = folder.appending(path: (named as NSString).lastPathComponent)
            if FileManager.default.fileExists(atPath: file.filePath) { return file }
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.filePath)) ?? []).sorted()
        return names.first { ($0 as NSString).deletingPathExtension == stem && WorkshopTool.fileCutter.fileExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.map { folder.appending(path: $0) }
    }

    public func handle(_ request: ExternalRequest) {
        switch request.page {
        case .workshop: openMain(); withAnimation(Theme.spring) { showsWorkshop = true }
        case .history: openHistory()
        case .settings: openSettings(settingsPage)
        case .main: openMain()
        case nil: openMain(); accept(request.files, origin: .external, preset: request.preset, starts: request.starts)
        }
    }

    // MARK: Jobs

    func requestThumbnail(_ url: URL, _ kind: MediaKind) {
        guard !settings.value.advanced.hidesThumbnails, requested.insert(url).inserted else { return }
        Task { if let picture = await Thumbnails.make(url, kind: kind, engine: center.engine) { thumbnails[url] = NSImage(cgImage: picture, size: .zero) } }
    }
    func setThumbnail(_ image: NSImage, for url: URL) { requested.insert(url); thumbnails[url] = image }

    func select(_ id: UUID, _ modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) { selection.formSymmetricDifference([id]) }
        else if modifiers.contains(.shift), let from = center.jobs.firstIndex(where: { selection.contains($0.id) }), let to = center.jobs.firstIndex(where: { $0.id == id }) { selection.formUnion(center.jobs[min(from, to)...max(from, to)].map(\.id)) }
        else { selection = [id] }
    }
    func removeSelection() { withAnimation(Theme.spring) { selection.forEach(center.remove) }; selection = [] }
    /// The result if there is one, otherwise the source.
    static func previewFile(_ job: Job) -> URL { job.outputs.first { FileManager.default.fileExists(atPath: $0.filePath) && !$0.isFolder } ?? job.source }
    var previewItems: [URL] { center.jobs.filter { selection.contains($0.id) }.map(Self.previewFile) }
    func reveal(_ job: Job) { reveal(job.outputs.isEmpty ? [job.source] : job.outputs) }
    func reveal(_ files: [URL]) {
        let present = files.filter { FileManager.default.fileExists(atPath: $0.filePath) }
        if present.isEmpty { show(tr("toast.gone"), symbol: "questionmark.folder", isWarning: true) } else { NSWorkspace.shared.activateFileViewerSelecting(present) }
    }

    func apply(_ remedy: Issue.Remedy, to job: Job) {
        switch remedy {
        case .openEngines: openSettings(.engines)
        case .chooseFolder: if let folder = Panels.folder(startingAt: job.source.deletingLastPathComponent().filePath) { center.retry(job.id) { $0.folder = URL(filePath: folder.expandedPath) } }
        case .encodeAudio: center.retry(job.id) { $0.encodesAllAudio = true }
        case .useSoftware: center.retry(job.id) { $0.avoidsHardware = true }
        case .ignoreSubtitles: center.retry(job.id) { $0.ignoresSubtitles = true }
        case .useMKV: center.retry(job.id) { if var preset = $0.preset, preset.kind == .video { preset.container = .mkv; $0.action = .convert(preset) } }
        case .retry: center.retry(job.id)
        }
    }

    func again(_ entry: HistoryEntry) {
        guard FileManager.default.fileExists(atPath: entry.source.filePath) else { return show(tr("toast.gone"), symbol: "questionmark.folder", isWarning: true) }
        openMain()
        add([Job(source: entry.source, action: entry.action, origin: .user, kind: FileTypes.kind(of: entry.source) ?? .video)], starts: true)
    }

    // MARK: Engine

    func install(_ formula: String? = nil) {
        guard installation == nil else { return }
        installation = 0
        installsWithBrew = formula != nil
        installationError = nil
        let report: @Sendable (Double) -> Void = { [weak self] fraction in Task { @MainActor in if self?.installation != nil { self?.installation = fraction } } }
        Task {
            let installer = EngineInstaller(support: support)
            do {
                if let formula { try await installer.installWithHomebrew(formula) } else { try await installer.installManaged(progress: report) }
                installation = nil
                await center.findEngine()
            } catch {
                installation = nil
                installationError = switch error as? EngineInstaller.Failure {
                case .noHomebrew: tr("engine.error.noHomebrew")
                case .homebrew(let text): tr("engine.error.homebrew") + "\n" + text
                case .checksumMismatch, .noChecksum: tr("engine.error.checksum")
                case .doesNotRun: tr("engine.error.doesNotRun")
                default: tr("engine.error.download")
                }
            }
        }
    }
    func removeManaged() { try? EngineInstaller(support: support).removeManaged(); Task { await center.findEngine() } }

    func checkForUpdates() {
        Task {
            await updates.check()
            settings.value.updates.lastCheck = Date()
            if case .available(let release) = updates.state, settings.value.updates.downloads { await updates.fetch(release) }
        }
    }
    func checkForUpdatesIfDue() {
        let own = settings.value.updates
        if own.checks, own.lastCheck.map({ $0.timeIntervalSinceNow < -86400 }) ?? true { checkForUpdates() }
    }
}

@MainActor func text(of issue: Issue) -> String { issue.detail.isEmpty || issue.code == .unknown ? tr("issue.\(issue.code.rawValue)") : tr("issue.\(issue.code.rawValue)") + " (\(issue.detail))" }
