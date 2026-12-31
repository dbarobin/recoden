import CoreGraphics
import Foundation
import RecodenCore

/// Lets the queue pause or end whatever a job is doing right now.
public final class JobControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: RunningProcess?
    private var paused = false
    private var cancelled = false
    public init() {}

    public var isCancelled: Bool { lock.withLock { cancelled } }
    func attach(_ process: RunningProcess?) {
        let (stops, suspends) = lock.withLock { self.process = process; return (cancelled, paused) }
        if stops { process?.stop() } else if suspends { process?.suspend() }
    }
    public func pause() { lock.withLock { paused = true; return process }?.suspend() }
    public func resume() { lock.withLock { paused = false; return process }?.resume() }
    public func cancel() { lock.withLock { cancelled = true; return process }?.stop() }
}

public enum ConverterEvent: Sendable {
    case media(MediaInfo)
    case command([String])
    case encoder(hardware: Bool)
    case progress(Double?, fps: Double?, speed: Double?, bytes: Int64?)
    case log(String)
    case note(String)
}

/// Does one job from start to end. Results appear under their final name only once they are complete.
public struct Converter: Sendable {
    let engine: Engine?
    let settings: Settings
    let journal: Journal
    public init(engine: Engine?, settings: Settings, journal: Journal) { self.engine = engine; self.settings = settings; self.journal = journal }

    static let isAppleSilicon: Bool = {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }()

    /// Everything the steps of one job share.
    private final class Run: @unchecked Sendable {
        let job: Job, control: JobControl, work: URL, folder: URL, report: @Sendable (ConverterEvent) -> Void
        var temporaries: [URL] = []
        init(job: Job, control: JobControl, work: URL, folder: URL, report: @escaping @Sendable (ConverterEvent) -> Void) { self.job = job; self.control = control; self.work = work; self.folder = folder; self.report = report }
    }

    /// `name` is the preset's name in the user's language, for "include the preset name".
    public func run(_ job: Job, presetName: String, control: JobControl, report: @escaping @Sendable (ConverterEvent) -> Void) async throws -> [URL] {
        guard FileManager.default.isReadableFile(atPath: job.source.filePath) else { throw Issue(FileManager.default.fileExists(atPath: job.source.filePath) ? .noPermission : .fileMissing) }
        let folder = try outputFolder(job)
        let work = FileManager.default.temporaryDirectory.appending(path: "Recoden/\(job.id.uuidString)")
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let run = Run(job: job, control: control, work: work, folder: folder, report: report)
        journal.begin(job.id, files: [])
        defer {
            // Whatever is left here was not finished.
            for file in run.temporaries { try? FileManager.default.removeItem(at: file) }
            try? FileManager.default.removeItem(at: work)
            journal.end(job.id)
        }
        do {
            let outputs = switch job.action {
            case .convert(let preset): try await convert(preset, presetName, run)
            case .tool(let tool): try await apply(tool, run)
            }
            for output in outputs { keepDates(of: job.source, on: output) }
            return outputs
        } catch {
            if control.isCancelled { throw CancellationError() }
            throw Self.issue(error)
        }
    }

    static func issue(_ error: any Error) -> any Error {
        if error is Issue || error is CancellationError { return error }
        let error = error as NSError
        let code = error.domain == NSPOSIXErrorDomain ? error.code : (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        if code == Int(ENOSPC) || code == Int(EDQUOT) || error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError { return Issue(.diskFull) }
        if code == Int(EACCES) || code == Int(EPERM) || code == Int(EROFS) { return Issue(.noPermission) }
        return Issue(.unknown, detail: error.localizedDescription)
    }

    // MARK: Files

    private func outputFolder(_ job: Job) throws -> URL {
        var folder = job.folder ?? (settings.output.destination == .custom ? URL(filePath: settings.output.folder.expandedPath) : job.source.deletingLastPathComponent())
        if settings.advanced.keepsSubfolders, !job.relativeFolder.isEmpty, job.folder != nil || settings.output.destination == .custom { folder.append(path: job.relativeFolder) }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw Issue(.folderMissing) }
        guard FileManager.default.isWritableFile(atPath: folder.filePath) else { throw Issue(.noPermission) }
        return folder
    }

    private func temporary(_ run: Run, _ ext: String, in folder: URL? = nil) -> URL {
        let url = Naming.temporary(for: folder ?? run.folder, extension: ext)
        run.temporaries.append(url)
        journal.add(run.job.id, file: url)
        return url
    }

    private func publish(_ file: URL, _ name: String, _ ext: String, _ run: Run, in folder: URL? = nil) throws -> URL {
        guard !run.control.isCancelled else { throw CancellationError() }
        guard file.isFolder || file.fileSize > 0 else { throw Issue(.outputEmpty) }
        return try Naming.publish(file, as: name, extension: ext, in: folder ?? run.folder)
    }

    private func keepDates(of source: URL, on output: URL) {
        guard settings.advanced.keepsCreationDate || settings.advanced.keepsModificationDate, let dates = try? source.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) else { return }
        var values = URLResourceValues(), output = output
        if settings.advanced.keepsModificationDate { values.contentModificationDate = dates.contentModificationDate }
        if settings.advanced.keepsCreationDate { values.creationDate = dates.creationDate }
        try? output.setResourceValues(values)
    }

    // MARK: FFmpeg

    private func requireEngine() throws -> Engine {
        guard let engine else { throw Issue(.engineMissing) }
        return engine
    }

    private func context(_ engine: Engine, _ job: Job) -> EncodeContext {
        var context = EncodeContext(engine: engine.capabilities)
        context.prefersHardware = settings.performance.prefersHardware && !job.avoidsHardware
        context.isAppleSilicon = Self.isAppleSilicon
        context.threads = settings.performance.cpu.threads()
        context.dvd = settings.general.dvdStandard
        context.makesCover = settings.advanced.makesCoverFromVideo
        context.encodesAllAudio = job.encodesAllAudio
        context.ignoresSubtitles = job.ignoresSubtitles
        if settings.appleMedia.isEnabled { context.mediaType = settings.appleMedia.kind.stik; context.genre = settings.appleMedia.genre }
        return context
    }

    /// Runs the steps of a plan. `from` and `to` are the part of the whole job they stand for.
    private func execute(_ plan: CommandPlan, _ engine: Engine, _ run: Run, from: Double = 0, to: Double = 1, folder: URL? = nil) async throws {
        run.report(.encoder(hardware: plan.usesHardware))
        var done = 0.0
        let total = plan.steps.reduce(0) { $0 + $1.weight }
        for step in plan.steps {
            guard !run.control.isCancelled else { throw CancellationError() }
            run.report(.command([engine.ffmpeg] + step.arguments))
            let log = LineBuffer(), parser = Locked(ProgressParser()), start = done, report = run.report
            let process = RunningProcess(path: engine.ffmpeg, arguments: step.arguments, folder: folder ?? run.work, quality: settings.performance.cpu.qualityOfService, onOutput: { line in
                guard let update = parser.withLock({ $0.feed(line) }) else { return }
                let inside = step.duration > 0 ? update.seconds.map { min(1, $0 / step.duration) } : nil
                report(.progress(inside.map { from + (to - from) * (start + step.weight * $0) / total }, fps: update.fps, speed: update.speed, bytes: update.bytes))
            }, onError: { log.append($0); report(.log($0)) })
            try process.start()
            journal.running(run.job.id, process.processIdentifier)
            run.control.attach(process)
            let status = await process.waitUntilExit()
            run.control.attach(nil)
            journal.running(run.job.id, nil)
            guard !run.control.isCancelled else { throw CancellationError() }
            guard status == 0 else { throw Issue.diagnose(log.text.components(separatedBy: "\n"), status: status) }
            done += step.weight
        }
    }

    /// A hardware encoder can refuse a size or a profile. The software one then takes over.
    private func withFallback(_ run: Run, _ context: EncodeContext, _ body: (CommandBuilder) async throws -> CommandPlan) async throws {
        var plan: CommandPlan?
        do { plan = try await body(CommandBuilder(context)) } catch let error as FailedPlan {
            guard error.plan.usesHardware, !run.control.isCancelled, [.hardwareFailed, .unknown, .crashed, .badSize, .outputEmpty].contains(error.issue.code) else { throw error.issue }
            var software = context
            software.prefersHardware = false
            run.report(.note("note.softwareFallback"))
            do { plan = try await body(CommandBuilder(software)) } catch let error as FailedPlan { throw error.issue }
        }
        _ = plan
    }
    private struct FailedPlan: Error { let plan: CommandPlan, issue: Issue }
    private func attempt(_ plan: CommandPlan, _ engine: Engine, _ run: Run, from: Double = 0, to: Double = 1, folder: URL? = nil) async throws -> CommandPlan {
        do { try await execute(plan, engine, run, from: from, to: to, folder: folder) } catch let issue as Issue { throw FailedPlan(plan: plan, issue: issue) }
        return plan
    }

    // MARK: Presets

    private func convert(_ preset: Preset, _ presetName: String, _ run: Run) async throws -> [URL] {
        let job = run.job, ext = preset.fileExtension
        let name = Naming.baseName(source: job.source, presetName: settings.output.includesPresetName ? presetName : nil, suffix: job.suffix)
        let output = temporary(run, ext)

        if preset.kind == .image {
            if preset.image.format == .webp { try await webP(preset.image, run, output) } else { try ImagePipeline.convert(preset.image, source: job.source, output: output) }
            return [try publish(output, name, ext, run)]
        }

        let engine = try requireEngine(), media = try await engine.probe(job.source)
        run.report(.media(media))
        var context = context(engine, job)
        if preset.kind == .video, preset.video.subtitles == .embed || preset.video.subtitles == .burn { context.subtitles = try prepare(job.sidecars, run) }
        try await withFallback(run, context) { try await attempt($0.plan(preset, media: media, source: job.source, output: output), engine, run, to: job.followUp == .none ? 1 : 0.9) }

        switch job.followUp {
        case .webOptimize where preset.container == .mp4 || preset.container == .mov || preset.container == .m4a:
            let second = temporary(run, ext)
            try await execute(CommandBuilder(context).webOptimize(media: engine.probe(output), source: output, output: second), engine, run, from: 0.9)
            return [try publish(second, name, ext, run)]
        case .hls where preset.kind == .video && preset.container != .gif:
            let stream = try await hls(HLSOptions(), engine, run, source: output, media: engine.probe(output), from: 0.9)
            return [try publish(output, name, ext, run), try publish(stream, name + " HLS", "", run)]
        default: return [try publish(output, name, ext, run)]
        }
    }

    /// Copies subtitles to the work folder as UTF-8, under names that need no escaping.
    private func prepare(_ sidecars: [Sidecar], _ run: Run) throws -> [PreparedSubtitle] {
        try sidecars.enumerated().compactMap { index, sidecar in
            guard let data = try? Data(contentsOf: sidecar.url), let text = SubtitleFinder.decode(data, fallback: settings.subtitles.encoding) else { run.report(.note("note.subtitleUnreadable")); return nil }
            let file = run.work.appending(path: "\(index).\(sidecar.url.pathExtension.lowercased())")
            try Data(text.utf8).write(to: file)
            return PreparedSubtitle(file: file, language: sidecar.language)
        }
    }

    /// ImageIO reads WebP but cannot write it, so FFmpeg or cwebp does the last step.
    private func webP(_ options: ImageOptions, _ run: Run, _ output: URL) async throws {
        var still = options
        still.format = .png
        let picture = run.work.appending(path: "picture.png")
        try ImagePipeline.convert(still, source: run.job.source, output: picture)
        if let engine, engine.capabilities.has("libwebp") {
            try await execute(CommandPlan(steps: [CommandStep(["-hide_banner", "-nostats", "-loglevel", "warning", "-y", "-i", "picture.png", "-c:v", "libwebp", "-quality", "\(options.quality)", "-frames:v", "1", "-f", "webp", "file:" + output.filePath])]), engine, run)
        } else if let tool = engine?.capabilities.webPTool ?? EngineLocator.webPTool {
            let arguments = ["-quiet", "-q", "\(options.quality)", "-metadata", options.keepsMetadata ? "all" : options.keepsColorProfile ? "icc" : "none", picture.filePath, "-o", output.filePath]
            run.report(.command([tool] + arguments))
            let result = try await Subprocess.run(tool, arguments, timeout: 300)
            guard result.status == 0 else { throw Issue(.unsupportedImage, detail: result.error) }
        } else { throw Issue(.webPMissing) }
    }

    // MARK: Workshop

    private func apply(_ tool: ToolRequest, _ run: Run) async throws -> [URL] {
        let job = run.job, source = job.source, ext = source.pathExtension.lowercased()
        let title = Naming.baseName(source: source, presetName: nil, suffix: job.suffix)
        switch tool {
        case .pdfFilter(let options):
            let output = temporary(run, "pdf")
            if try !PDFPipeline.run(options, source: source, output: output) { run.report(.note("note.pdfAlreadySmall")) }
            return [try publish(output, title, "pdf", run)]

        case .colorReplace(let options) where FileTypes.kind(of: source) == .image:
            let ext = ImagePipeline.replacementFormat(source).fileExtension, output = temporary(run, ext)
            try ImagePipeline.replaceColor(options, source: source, output: output)
            return [try publish(output, title, ext, run)]

        default: break
        }

        let engine = try requireEngine(), context = context(engine, job)
        let media = try await engine.probe(source)
        run.report(.media(media))

        switch tool {
        case .pdfFilter: return []
        case .colorReplace(let options):
            let output = temporary(run, "mp4")
            try await withFallback(run, context) { try await attempt($0.colorReplace(options, media: media, source: source, output: output), engine, run) }
            return [try publish(output, title, "mp4", run)]

        case .audioToVideo(let options):
            var picture: CGImage?
            if let image = options.image { picture = try ImagePipeline.load(image, limit: 4096) }
            else if let cover = media.cover {
                let file = run.work.appending(path: "embedded.png")
                let result = try await Subprocess.run(engine.ffmpeg, ["-v", "error", "-y", "-nostdin", "-i", "file:" + source.filePath, "-map", "0:\(cover.index)", "-frames:v", "1", "-update", "1", file.filePath])
                if result.status == 0 { picture = try? ImagePipeline.load(file, limit: 4096) }
            }
            try ImagePipeline.backdrop(picture, size: options.size, to: run.work.appending(path: "still.png"))
            let ext = options.container.fileExtension, output = temporary(run, ext)
            try await withFallback(run, context) { try await attempt($0.audioToVideo(options, media: media, source: source, picture: "still.png", output: output), engine, run) }
            return [try publish(output, title, ext, run)]

        case .fileCutter(let options): return try await cut(options, engine, context, media, run, title)

        case .hls(let options):
            let folder = try await hls(options, engine, run, source: source, media: media)
            return [try publish(folder, title + " HLS", "", run)]

        case .ipCamera(let options):
            let isHEVC = media.video?.codec == "hevc"
            guard media.video?.codec == "h264" || isHEVC else { throw Issue(.noVideo) }
            var fps = options.fps
            if fps == nil {
                let trace = try await Subprocess.run(engine.ffmpeg, CommandBuilder.traceHeaders(source, isHEVC: isHEVC))
                fps = CommandBuilder.frameRate(inTrace: trace.error, isHEVC: isHEVC)
                if fps == nil { run.report(.note("note.assumedFrameRate")) }
            }
            let output = temporary(run, "mp4")
            try await execute(CommandBuilder(context).ipCamera(fps: fps ?? 25, isHEVC: isHEVC, bytes: source.fileSize, source: source, output: output), engine, run)
            return [try publish(output, title, "mp4", run)]

        case .webOptimize:
            let output = temporary(run, ext)
            try await execute(CommandBuilder(context).webOptimize(media: media, source: source, output: output), engine, run)
            return [try publish(output, title, ext, run)]

        case .metadata(let options):
            var cover: String?
            if let image = options.cover {
                cover = "cover.jpg"
                try ImagePipeline.write(ImagePipeline.load(image, limit: 1400), "public.jpeg", to: run.work.appending(path: "cover.jpg"))
            }
            // Next to the original, so that replacing it is a single step.
            let folder = options.replacesOriginal ? source.deletingLastPathComponent() : run.folder, output = temporary(run, ext, in: folder)
            try await execute(CommandBuilder(context).metadata(options, cover: cover, media: media, source: source, output: output), engine, run)
            guard options.replacesOriginal else { return [try publish(output, title, ext, run)] }
            guard !run.control.isCancelled else { throw CancellationError() }
            guard output.fileSize > 0 else { throw Issue(.outputEmpty) }
            _ = try FileManager.default.replaceItemAt(source, withItemAt: output)
            return [source]
        }
    }

    private func cut(_ options: CutterOptions, _ engine: Engine, _ context: EncodeContext, _ media: MediaInfo, _ run: Run, _ title: String) async throws -> [URL] {
        let source = run.job.source, list: SegmentList
        if let file = options.list {
            do { list = try SegmentList.load(file, encoding: settings.subtitles.encoding, fps: media.video?.fps ?? 25) } catch { throw Issue(.badSegments) }
        } else { list = SegmentList(segments: SegmentList.chapters(media.chapters), album: media.tags["album"] ?? media.tags["title"]) }
        let segments = list.segments.filter { media.duration <= 0 || $0.start < media.duration }
        guard !segments.isEmpty else { throw Issue(options.list == nil ? .noChapters : .badSegments) }

        // All pieces go into one folder, which appears when the last piece is done.
        let folder = temporary(run, ""), ext = CommandBuilder.cutExtension(source, mode: options.mode, media: media), digits = max(2, "\(segments.count)".count)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, segment) in segments.enumerated() {
            let number = String(format: "%0\(digits)d", index + 1), label = segment.title.map(Naming.clean)
            let name = options.numbersFiles || label == nil ? label.map { "\(number) \($0)" } ?? "\(title) \(number)" : label!
            let output = Naming.free(name, extension: ext, in: folder), share = Double(segments.count)
            try await withFallback(run, context) {
                try? FileManager.default.removeItem(at: output)
                return try await attempt($0.cut(segment, number: index + 1, of: segments.count, album: list.album, mode: options.mode, media: media, source: source, output: output), engine, run, from: Double(index) / share, to: Double(index + 1) / share)
            }
            guard output.fileSize > 0 else { throw Issue(.outputEmpty) }
        }
        return [try publish(folder, title, "", run)]
    }

    /// Returns the unfinished folder with the playlists.
    private func hls(_ options: HLSOptions, _ engine: Engine, _ run: Run, source: URL, media: MediaInfo, from: Double = 0) async throws -> URL {
        let folder = temporary(run, "")
        try await withFallback(run, context(engine, run.job)) {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // FFmpeg runs inside the folder: "%" in a path would be read as a pattern.
            return try await attempt($0.hls(options, media: media, source: source), engine, run, from: from, folder: folder)
        }
        guard folder.appending(path: "master.m3u8").fileSize > 0 else { throw Issue(.outputEmpty) }
        return folder
    }
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { lock.withLock { body(&value) } }
}
