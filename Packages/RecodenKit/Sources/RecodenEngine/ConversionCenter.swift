import Foundation
import Observation
import RecodenCore

public enum CenterEvent: Sendable {
    case failed(Job)
    /// Nothing is left to do. Counts what happened since the queue last stood still.
    case allFinished(completed: Int, failed: Int)
    case appleMediaFailed(String)
}

/// Runs the list: how many jobs at once, in which order, and what happens around them.
@MainActor @Observable
public final class ConversionCenter {
    public enum EngineState: Equatable { case checking, ready(Engine), missing, broken(String) }

    public private(set) var jobs: [Job] = []
    public private(set) var engineState = EngineState.checking
    /// No new job starts while this is on.
    public private(set) var isPaused = false
    public private(set) var historyVersion = 0

    @ObservationIgnored public let settings: SettingsStore
    @ObservationIgnored public let history: HistoryStore?
    @ObservationIgnored public var onEvent: (CenterEvent) -> Void = { _ in }
    /// The translated name of a preset, for file names.
    @ObservationIgnored public var presetName: (Preset) -> String = { $0.name }
    @ObservationIgnored private let journal: Journal
    @ObservationIgnored private let locator: EngineLocator
    @ObservationIgnored private var controls: [UUID: JobControl] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var estimates: [UUID: RemainingTime] = [:]
    @ObservationIgnored private var probes: Task<Void, Never>?
    @ObservationIgnored private var completed = 0
    @ObservationIgnored private var failed = 0
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var search = 0
    @ObservationIgnored private let wakeLock = WakeLock()

    public init(settings: SettingsStore, support: SupportFolder, history: HistoryStore?, journal: Journal? = nil, locator: EngineLocator? = nil) {
        self.settings = settings
        self.history = history
        self.journal = journal ?? Journal(url: support.journal)
        self.locator = locator ?? EngineLocator(support: support)
        settings.onChange { [weak self] old, new in
            guard let self else { return }
            if old.engine != new.engine { Task { await self.findEngine() } }
            if old.performance.cpu != new.performance.cpu { self.fill() }
            if old.history != new.history { try? self.history?.trim(new.history); self.historyVersion += 1 }
        }
    }

    public var engine: Engine? { if case .ready(let engine) = engineState { engine } else { nil } }
    public var running: [Job] { jobs.filter(\.status.isActive) }
    public var waiting: [Job] { jobs.filter { $0.status == .waiting } }
    public var isWorking: Bool { jobs.contains { $0.status == .running || $0.status == .waiting && $0.isReady } }
    /// The progress of everything that was started, for the Dock.
    public var overallFraction: Double {
        let started = jobs.filter { $0.status.isActive || $0.status == .waiting && $0.isReady }
        return started.isEmpty ? 0 : started.reduce(0) { $0 + ($1.fraction ?? 0) } / Double(started.count)
    }

    public func start() async {
        journal.cleanUp()
        try? history?.trim(settings.value.history)
        await findEngine()
    }

    public func findEngine() async {
        search += 1
        let mine = search
        if engine == nil { engineState = .checking }
        let state: EngineState
        do { state = .ready(try await locator.locate(settings.value.engine)) }
        catch EngineLocator.Failure.doesNotRun(let path) { state = .broken(path) }
        catch { state = .missing }
        // A newer search, with other settings, has the last word.
        guard mine == search else { return }
        engineState = state
        inspect()
        fill()
    }

    /// For tests and pictures of the app.
    public func present(_ jobs: [Job], engine: Engine?) { self.jobs = jobs; engineState = engine.map(EngineState.ready) ?? .missing }

    // MARK: The list

    public func add(_ new: [Job], starts: Bool) {
        var new = new
        for index in new.indices {
            new[index].isReady = starts
            if new[index].kind == .video, new[index].sidecars.isEmpty { new[index].sidecars = SubtitleFinder.sidecars(for: new[index].source, settings: settings.value.subtitles) }
        }
        jobs += new
        inspect()
        fill()
    }

    /// Reads the new files one after another, for sizes and lengths before anything starts.
    private func inspect() {
        guard probes == nil, let engine else { return }
        probes = Task {
            while let job = jobs.first(where: { $0.media == nil && $0.status == .waiting && $0.kind != .image && $0.kind != .document && !unreadable.contains($0.id) }) {
                if let media = try? await engine.probe(job.source) { update(job.id) { $0.media = media } } else { unreadable.insert(job.id) }
            }
            probes = nil
        }
    }
    @ObservationIgnored private var unreadable: Set<UUID> = []

    public func update(_ id: UUID, _ change: (inout Job) -> Void) { if let index = jobs.firstIndex(where: { $0.id == id }) { change(&jobs[index]) } }

    /// Only jobs that have not started can change.
    public func setPreset(_ preset: Preset, for id: UUID) {
        update(id) { job in
            guard job.status == .waiting || job.status.isFinished, preset.accepts(job.kind) else { return }
            if job.status.isFinished { job.reset(); job.isReady = false }
            job.action = .convert(preset)
        }
    }

    public func startAll() {
        isPaused = false
        for index in jobs.indices {
            if jobs[index].status == .waiting { jobs[index].isReady = true }
            if jobs[index].status == .paused { resume(jobs[index].id) }
        }
        fill()
    }
    public func start(_ id: UUID) {
        isPaused = false
        update(id) { if $0.status == .waiting { $0.isReady = true } }
        fill()
    }
    public func pauseAll() {
        isPaused = true
        for job in jobs where job.status == .running { pause(job.id) }
    }
    public func pause(_ id: UUID) {
        guard let control = controls[id] else { return }
        control.pause()
        estimates[id]?.restart()
        update(id) { $0.status = .paused; $0.fps = nil; $0.speed = nil; $0.remaining = nil }
    }
    public func resume(_ id: UUID) {
        guard let control = controls[id] else { return }
        control.resume()
        update(id) { $0.status = .running }
    }
    public func cancel(_ id: UUID) {
        if let control = controls[id] { control.cancel() } else { update(id) { if $0.status == .waiting { $0.status = .cancelled; $0.isReady = false } } }
    }
    public func retry(_ id: UUID, change: (inout Job) -> Void = { _ in }) {
        update(id) { guard $0.status.isFinished else { return }; $0.reset(); change(&$0); $0.isReady = true }
        isPaused = false
        fill()
    }
    public func remove(_ id: UUID) {
        controls[id]?.cancel()
        jobs.removeAll { $0.id == id }
    }
    public func clear() {
        controls.values.forEach { $0.cancel() }
        jobs = []
    }
    /// Failed files stay, so that they are not overlooked.
    public func clearCompleted() { jobs.removeAll { $0.status == .completed } }
    public func clearFinished() { jobs.removeAll(where: \.status.isFinished) }

    // MARK: Running

    private func fill() {
        guard !isStopped, engineState != .checking else { return }
        let limit = settings.value.performance.cpu.concurrentJobs
        while !isPaused, controls.count < limit, let next = jobs.first(where: { $0.status == .waiting && $0.isReady }) { launch(next) }
        wakeLock.isHeld = settings.value.performance.preventsSleep && !controls.isEmpty
    }

    private func launch(_ job: Job) {
        let control = JobControl(), id = job.id, settings = settings.value
        controls[id] = control
        estimates[id] = RemainingTime()
        update(id) { $0.status = .running; $0.startedAt = Date() }
        let converter = Converter(engine: engine, settings: settings, journal: journal), name = job.preset.map(presetName) ?? ""
        // Events keep their order on the way to the main actor.
        let (events, sender) = AsyncStream.makeStream(of: ConverterEvent.self)
        let listener = Task { for await event in events { receive(event, id) } }
        tasks[id] = Task {
            let result: Result<[URL], any Error>
            do { result = .success(try await Self.convert(converter, job, name, control) { sender.yield($0) }) } catch { result = .failure(error) }
            sender.finish()
            await listener.value
            await finish(job, result, settings)
        }
    }

    /// Off the main actor: ImageIO and Quartz work in place.
    private nonisolated static func convert(_ converter: Converter, _ job: Job, _ name: String, _ control: JobControl, _ report: @escaping @Sendable (ConverterEvent) -> Void) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) { try await converter.run(job, presetName: name, control: control, report: report) }.value
    }

    private func receive(_ event: ConverterEvent, _ id: UUID) {
        switch event {
        case .media(let media): update(id) { $0.media = media }
        case .command(let command): update(id) { $0.commands.append(command); $0.log.append("$ " + command.map(Job.quoted).joined(separator: " ")) }
        case .encoder(let hardware): update(id) { $0.usedHardware = hardware }
        case .log(let line): update(id) { $0.log.append(line); if $0.log.count > 600 { $0.log.removeSubrange(100..<200) } }
        case .note(let note): update(id) { $0.note = note }
        case .progress(let fraction, let fps, let speed, let bytes):
            guard jobs.first(where: { $0.id == id })?.status == .running else { return }
            let remaining = fraction.flatMap { estimates[id]?.update($0, at: Date()) }
            update(id) { job in
                // A second try after a failed encoder starts over; otherwise the bar never moves back.
                if let fraction { job.fraction = fraction < 0.02 ? fraction : max(job.fraction ?? 0, fraction) }
                job.fps = fps.flatMap { $0 > 0 ? $0 : nil }
                job.speed = speed
                job.remaining = remaining
                job.outputBytes = bytes
            }
        }
    }

    private func finish(_ started: Job, _ result: Result<[URL], any Error>, _ settings: Settings) async {
        let id = started.id
        var outputs: [URL] = []
        controls[id] = nil
        tasks[id] = nil
        estimates[id] = nil
        // A job that was removed from the list while running still counts as cancelled.
        var job = jobs.first { $0.id == id } ?? started
        job.finishedAt = Date()
        job.fps = nil; job.speed = nil; job.remaining = nil
        switch result {
        case .success(let files):
            outputs = files
            job.status = .completed
            job.fraction = 1
            job.outputs = files
            job.outputBytes = files.reduce(0) { $0 + Self.size($1) }
            completed += 1
        case .failure(let error):
            job.fraction = nil
            job.outputBytes = nil
            if error is CancellationError { job.status = .cancelled } else { job.status = .failed; job.issue = error as? Issue ?? Issue(.unknown, detail: error.localizedDescription); failed += 1 }
        }
        update(id) { $0 = job }
        if job.status != .cancelled {
            try? history?.add(HistoryEntry(job))
            try? history?.trim(settings.history)
            historyVersion += 1
        }
        if job.status == .failed { onEvent(.failed(job)) }
        fill()
        if !outputs.isEmpty {
            tidy(job, settings)
            if settings.appleMedia.isEnabled, job.preset != nil, job.kind != .image { await importToApple(job, outputs, settings) }
        }
        if !isStopped, controls.isEmpty, !jobs.contains(where: { $0.status == .waiting && $0.isReady }), completed + failed > 0 {
            let counts = (completed, failed)
            completed = 0
            failed = 0
            onEvent(.allFinished(completed: counts.0, failed: counts.1))
        }
    }

    private static func size(_ url: URL) -> Int64 {
        guard url.isFolder else { return url.fileSize }
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { ($0 as? URL)?.fileSize } ?? []
        return files.reduce(0, +)
    }

    /// Moves originals to the Trash, but only once no other job still needs them.
    private func tidy(_ job: Job, _ settings: Settings) {
        guard job.preset != nil, !jobs.contains(where: { $0.source == job.source && $0.id != job.id && $0.status != .completed }) else { return }
        if settings.advanced.trashesOriginal { try? FileManager.default.trashItem(at: job.source, resultingItemURL: nil) }
        if settings.advanced.trashesSubtitles, job.kind == .video, let options = job.preset?.video, options.subtitles == .embed || options.subtitles == .burn, job.preset?.kind == .video, job.preset?.container.subtitleCodec != nil || options.subtitles == .burn, !job.ignoresSubtitles {
            for sidecar in job.sidecars { try? FileManager.default.trashItem(at: sidecar.url, resultingItemURL: nil) }
        }
    }

    private func importToApple(_ job: Job, _ outputs: [URL], _ settings: Settings) async {
        for output in outputs where AppleMedia.accepts(output) {
            do {
                let copied = try await AppleMedia.add(output, settings: settings.appleMedia)
                // The app may play the file from where it is. Then it has to stay.
                if settings.appleMedia.removesFile {
                    if copied { try? FileManager.default.trashItem(at: output, resultingItemURL: nil) } else { update(job.id) { $0.note = "note.appleKeepsFile" } }
                }
            } catch { onEvent(.appleMediaFailed((error as? AppleMedia.Failure)?.message ?? "")) }
        }
    }

    /// Ends every job and returns once no program is left. Call before quitting.
    public func stop() async {
        isStopped = true
        controls.values.forEach { $0.cancel() }
        for task in Array(tasks.values) { await task.value }
        wakeLock.isHeld = false
    }
}
