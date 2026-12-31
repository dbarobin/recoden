#if DEBUG
import AppKit
import RecodenCore
import RecodenEngine
import SwiftUI

/// Draws every screen into a folder with made-up files: Recoden --snapshots <folder> [name] [language-theme]
/// Nothing here starts FFmpeg or touches the user's settings.
@MainActor
enum Snapshots {
    static func write(to folder: URL, only: String?, variant: String? = nil) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (language, dark) in [(AppLanguage.zhHans, false), (.en, false), (.zhHans, true), (.en, true)] {
            let suffix = "\(language.rawValue)-\(dark ? "dark" : "light")"
            if let variant, variant != suffix { continue }
            L10n.shared.use(language)
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            func save<V: View>(_ name: String, _ width: CGFloat, _ height: CGFloat, isWindow: Bool = false, _ view: V) async {
                if let only, !name.hasPrefix(only) { return }
                await draw(view, CGSize(width: width, height: height), dark, folder.appending(path: "\(name)-\(suffix).png"), isWindow: isWindow)
            }
            func sheet<V: View>(_ name: String, _ width: CGFloat, _ height: CGFloat, _ view: V) async { await save(name, width, height, view.background(Theme.background).prismatic()) }

            let model = sample(language)
            await save("main", 980, 640, isWindow: true, MainView(model: model))
            model.settings.value.general.displayMode = .list
            model.showsWorkshop = true
            await save("workshop", 1040, 660, isWindow: true, MainView(model: model))
            let empty = sample(language, isEmpty: true)
            await save("empty", 860, 560, isWindow: true, MainView(model: empty))
            empty.center.present([], engine: nil)
            await save("noengine", 860, 560, isWindow: true, MainView(model: empty))
            model.selectedGroup = model.library.groups.first?.id
            for page in SettingsPage.allCases {
                model.settingsPage = page
                await save("settings-\(page.rawValue)", 1000, [.general: 1420, .advanced: 760, .workshop: 900, .presets: 1080][page] ?? 700, isWindow: true, SettingsView(model: model))
            }
            model.settingsSearch = language == .en ? "subtitle" : "字幕"
            await save("settings-search", 1000, 600, isWindow: true, SettingsView(model: model))
            await sheet("onboarding", 540, 640, OnboardingView(model: model))
            await sheet("guide", 500, 400, GuideSheet(model: model))
            await sheet("presetmenu", 330, 500, PresetMenu(model: model) { _ in })
            for tool in WorkshopTool.allCases { await sheet("tool-\(tool.rawValue)", 560, tool == .multiPreset ? 720 : 600, ToolSheet(model: model, tool: tool, files: [URL(filePath: "/Movies/" + (tool == .pdfFilter ? "Report.pdf" : tool == .metadata ? "Tide.m4a" : "Harbour.mp4"))])) }
            if let failed = model.center.jobs.first(where: { $0.status == .failed }) { await sheet("diagnostics", 580, 460, DiagnosticsSheet(model: model, id: failed.id)) }
            await save("debug", 760, 560, VStack(spacing: 16) { DebugPage(model: model, file: URL(filePath: "/Movies/Harbour Timelapse.mov"), media: model.center.jobs[0].media) }.padding(24).background(Theme.background).prismatic())
        }
        UserDefaults.standard.removePersistentDomain(forName: "io.github.dbarobin.recoden.snapshots.\(getpid())")
        print("Wrote snapshots to \(folder.path)")
    }

    private static func draw<V: View>(_ view: V, _ size: CGSize, _ dark: Bool, _ url: URL, isWindow: Bool) async {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), styleMask: isWindow ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless], backing: .buffered, defer: false)
        if isWindow {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            if !url.lastPathComponent.hasPrefix("settings-") { window.toolbar = NSToolbar(identifier: "Snapshot"); window.toolbarStyle = .unified }
        }
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top).background(Theme.background))
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(220))
        let frame = isWindow ? host.superview ?? host : host
        if let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.close()
    }

    private static func sample(_ language: AppLanguage, isEmpty: Bool = false) -> AppModel {
        // One for each process, because several draw at the same time.
        let suite = "io.github.dbarobin.recoden.snapshots.\(getpid())"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsStore(defaults: defaults)
        settings.value.general.language = language
        let support = SupportFolder(url: FileManager.default.temporaryDirectory.appending(path: "recoden-snapshots-\(UUID().uuidString)"))
        try? support.create()
        let history = try? HistoryStore(url: support.history)
        let center = ConversionCenter(settings: settings, support: support, history: history)
        let model = AppModel(settings: settings, center: center, support: support, savesLibrary: false)
        let isEnglish = language == .en
        model.edit { $0.groups = [CustomGroup(name: isEnglish ? "Publish" : "发布套装", presetIDs: ["h264", "webm", "webp"], suffix: "-web", followUp: .webOptimize), CustomGroup(name: isEnglish ? "Phone and archive" : "手机与存档", presetIDs: ["iphone1080", "prores"])] }
        var capabilities = EngineCapabilities()
        capabilities.version = "9.1"
        capabilities.encoders = ["h264_videotoolbox", "hevc_videotoolbox", "prores_videotoolbox", "libx264", "libx265", "libsvtav1", "libvpx-vp9", "aac", "aac_at", "libmp3lame", "flac", "alac", "libopus", "ac3", "mpeg2video", "gif", "pcm_s16le"]
        capabilities.accelerators = ["videotoolbox"]
        capabilities.scalerConvertsHDR = true
        capabilities.webPTool = "/opt/homebrew/bin/cwebp"
        let engine = Engine(ffmpeg: "/opt/homebrew/bin/ffmpeg", ffprobe: "/opt/homebrew/bin/ffprobe", source: .homebrew, probeVersion: "9.1", capabilities: capabilities)
        let jobs = isEmpty ? [] : jobs(isEnglish, model)
        center.present(jobs, engine: engine)
        for (index, job) in jobs.enumerated() where job.kind != .audio && job.kind != .document { model.setThumbnail(scene(index), for: job.source) }
        for (index, job) in jobs.enumerated() where job.status.isFinished { try? history?.add(HistoryEntry(date: Date(timeIntervalSince1970: 1_798_700_000 - Double(index) * 5400), source: job.source, outputs: [], action: job.action, status: job.status, sourceBytes: job.sourceBytes, outputBytes: job.outputBytes ?? 0, duration: 74, issue: job.issue)) }
        return model
    }

    private static func jobs(_ isEnglish: Bool, _ model: AppModel) -> [Job] {
        func job(_ name: String, _ kind: MediaKind, _ action: JobAction, _ status: JobStatus, _ megabytes: Double, _ change: (inout Job) -> Void = { _ in }) -> Job {
            var job = Job(source: URL(filePath: "/Movies/" + name), action: action, origin: .user, kind: kind)
            job.status = status
            job.sourceBytes = Int64(megabytes * 1_000_000)
            change(&job)
            return job
        }
        func film(_ seconds: Double, _ megabits: Double) -> MediaInfo {
            var media = MediaInfo(), picture = MediaInfo.Stream(), sound = MediaInfo.Stream()
            picture.kind = .video; picture.codec = "hevc"; picture.profile = "Main 10"; picture.width = 3840; picture.height = 2160; picture.fps = 29.97; picture.pixelFormat = "yuv420p10le"; picture.transfer = "smpte2084"
            sound.index = 1; sound.kind = .audio; sound.codec = "aac"; sound.sampleRate = 48000; sound.channels = 2; sound.channelLayout = "stereo"; sound.language = "eng"; sound.bitRate = 256_000
            media.streams = [picture, sound]; media.duration = seconds; media.bitRate = megabits * 1_000_000; media.format = "QuickTime / MOV"; media.size = Int64(seconds * megabits * 125_000)
            return media
        }
        func preset(_ id: String) -> JobAction { .convert(model.library.preset(id)!) }
        return [
            job(isEnglish ? "Harbour Timelapse.mov" : "维港延时.mov", .video, preset("hevc"), .running, 1840) { $0.media = film(214, 68); $0.fraction = 0.64; $0.fps = 142; $0.speed = 4.7; $0.remaining = 16; $0.usedHardware = true; $0.outputBytes = 286_000_000 },
            job(isEnglish ? "Tide Studies.flac" : "潮汐练习曲.flac", .audio, preset("aac"), .running, 42) { $0.fraction = 0.28; $0.speed = 96; $0.remaining = 3 },
            job(isEnglish ? "Night Ferry.mkv" : "夜渡.mkv", .video, preset("h264"), .waiting, 912) { $0.media = film(1325, 5.5); $0.sidecars = [Sidecar(url: URL(filePath: "/Movies/Night Ferry.zh-Hans.srt"), language: "chi")] },
            job(isEnglish ? "Lookout.heic" : "观景台.heic", .image, preset("jpeg"), .completed, 6.1) { $0.outputBytes = 2_300_000 },
            job(isEnglish ? "Annual Report.pdf" : "年度报告.pdf", .document, .tool(.pdfFilter(PDFFilterOptions())), .completed, 38.4) { $0.outputBytes = 6_900_000 },
            job(isEnglish ? "Interview.avi" : "采访.avi", .video, preset("webm"), .failed, 330) { $0.issue = Issue(.audioNotAllowed); $0.log = ["Only VP8 or VP9 or AV1 video and Vorbis or Opus audio and WebVTT subtitles are supported for WebM."] },
        ]
    }

    /// Hills in the palette's colors, in place of real pictures.
    private static func scene(_ seed: Int) -> NSImage {
        NSImage(size: NSSize(width: 480, height: 270), flipped: true) { frame in
            let skies: [(UInt32, UInt32)] = [(0x16324A, 0x6DAAD9), (0x0F1F33, 0x3D5A99), (0x101C2C, 0x2B5B84), (0x5F9FC4, 0xD5E8EA), (0x1D7280, 0xB9DDD9), (0x243B4F, 0x53BAC9)]
            let sky = skies[seed % skies.count]
            NSGradient(starting: NSColor(hex: sky.0), ending: NSColor(hex: sky.1))?.draw(in: frame, angle: 90)
            for layer in 0..<4 {
                let path = NSBezierPath(), base = 120 + Double(layer) * 38
                path.move(to: NSPoint(x: 0, y: 270))
                for x in stride(from: 0.0, through: 480, by: 6) { path.line(to: NSPoint(x: x, y: base + sin(x / (70 - Double(layer) * 9) + Double(seed * 3 + layer * 2)) * (26 - Double(layer) * 4) + sin(x / 23 + Double(seed)) * 6)) }
                path.line(to: NSPoint(x: 480, y: 270)); path.close()
                (NSColor(hex: sky.0).blended(withFraction: 0.18 * Double(layer), of: NSColor(hex: 0x0B141C)) ?? .black).withAlphaComponent(0.62 + Double(layer) * 0.1).setFill()
                path.fill()
            }
            return true
        }
    }
}
#endif
