import AppKit
import RecodenCore
import RecodenEngine
import SwiftUI

struct GeneralPage: View {
    let model: AppModel
    private static let languages = ["", "chi", "eng", "jpn", "kor", "fre", "ger", "spa", "ita", "por", "rus", "ara", "vie", "tha"]

    var body: some View {
        @Bindable var settings = model.settings
        SettingsGroup(title: tr("group.appearance")) {
            SettingsRow("general.display") {
                Segments(values: Settings.DisplayMode.allCases, selection: $settings.value.general.displayMode) { tr("display.\($0.rawValue)") }
            }
            SettingsRow("general.theme") { Segments(values: AppAppearance.allCases, selection: $settings.value.general.appearance) { tr("theme.\($0.rawValue)") } }
            SettingsRow("general.language") { Choice(label: tr("general.language"), values: AppLanguage.allCases, selection: $settings.value.general.language) { $0 == .system ? tr("theme.system") : $0 == .en ? "English" : "简体中文" } }
            SwitchRow("general.transparency", isOn: $settings.value.general.reducesTransparency)
            SettingsRow("general.login") { LoginToggle() }
            SwitchRow("general.menuBar", caption: "general.menuBar.hint", isOn: $settings.value.general.showsMenuBar)
        }
        SettingsGroup(title: tr("group.output")) {
            SettingsRow("output.where") {
                HStack(spacing: 8) {
                    Choice(label: tr("output.where"), values: Settings.Destination.allCases, selection: $settings.value.output.destination) { tr("destination.\($0.rawValue)") }
                    if settings.value.output.destination == .custom { FolderField(path: settings.value.output.folder) { settings.value.output.folder = $0 }.frame(width: 230) }
                }
            }
            SwitchRow("output.presetName", caption: "output.presetName.hint", isOn: $settings.value.output.includesPresetName)
        }
        SettingsGroup(title: tr("group.finished")) {
            SwitchRow("finished.sound", isOn: $settings.value.finished.playsSound)
            SwitchRow("finished.bounce", isOn: $settings.value.finished.bouncesDock)
            SwitchRow("finished.notify", isOn: $settings.value.finished.notifies)
            SwitchRow("finished.clear", isOn: $settings.value.finished.clearsList)
            SwitchRow("finished.sleep", caption: "finished.sleep.hint", isOn: $settings.value.finished.sleeps)
            SwitchRow("finished.quit", isOn: $settings.value.finished.quits)
        }
        SettingsGroup(title: tr("group.performance")) {
            SettingsRow("general.cpu", caption: "general.cpu.hint") { Choice(label: tr("general.cpu"), values: Settings.CPUUsage.allCases, selection: $settings.value.performance.cpu) { tr("cpu.\($0.rawValue)") } }
            SwitchRow("general.hardware", caption: "general.hardware.hint", isOn: $settings.value.performance.prefersHardware)
            SwitchRow("general.awake", isOn: $settings.value.performance.preventsSleep)
        }
        SettingsGroup(title: tr("group.subtitles")) {
            SwitchRow("subtitles.files", caption: "subtitles.files.hint", isOn: $settings.value.subtitles.detectsFiles)
            SwitchRow("subtitles.language", isOn: $settings.value.subtitles.detectsLanguage)
            SettingsRow("subtitles.encoding", caption: "subtitles.encoding.hint") { Choice(label: tr("subtitles.encoding"), values: TextEncoding.allCases, selection: $settings.value.subtitles.encoding) { $0.title } }
            SettingsRow("subtitles.default") { Choice(label: tr("subtitles.default"), values: Self.languages, selection: $settings.value.subtitles.language) { languageName($0) } }
        }
        SettingsGroup(title: tr("group.dvd")) {
            SettingsRow("general.dvd", caption: "general.dvd.hint") { Segments(values: Settings.DVDStandard.allCases, selection: $settings.value.general.dvdStandard) { $0.rawValue.uppercased() } }
        }
    }
}

@MainActor func languageName(_ code: String) -> String { code.isEmpty ? tr("language.none") : L10n.shared.locale.localizedString(forLanguageCode: ["chi": "zh", "fre": "fr", "ger": "de"][code] ?? code) ?? code }

struct AppleMediaPage: View {
    let model: AppModel
    @State private var playlists: [String] = []
    @State private var failure = false
    var body: some View {
        @Bindable var settings = model.settings
        let isOn = settings.value.appleMedia.isEnabled
        SettingsGroup { SwitchRow("apple.add", caption: "apple.add.hint", isOn: $settings.value.appleMedia.isEnabled) }
        SettingsGroup {
            SettingsRow("apple.playlist", caption: "apple.playlist.hint") {
                HStack(spacing: 6) {
                    Choice(label: tr("apple.playlist"), values: [""] + playlists + (playlists.contains(settings.value.appleMedia.playlist) || settings.value.appleMedia.playlist.isEmpty ? [] : [settings.value.appleMedia.playlist]), selection: $settings.value.appleMedia.playlist) { $0.isEmpty ? tr("apple.library") : $0 }
                    IconButton(title: tr("apple.load"), symbol: "arrow.clockwise") { load() }
                }
            }
            SwitchRow("apple.remove", caption: "apple.remove.hint", isOn: $settings.value.appleMedia.removesFile)
            SettingsRow("apple.kind", caption: "apple.kind.hint") { Choice(label: tr("apple.kind"), values: Settings.MediaKindTag.allCases, selection: $settings.value.appleMedia.kind) { tr("mediaKind.\($0.rawValue)") } }
            SettingsRow("apple.genre") { TextInput(title: tr("apple.genre"), text: $settings.value.appleMedia.genre).frame(width: 200) }
        }
        .disabled(!isOn).opacity(isOn ? 1 : 0.5)
        if failure { Notice(text: tr("apple.denied")) }
    }
    private func load() { Task { do { playlists = try await AppleMedia.playlists(); failure = false } catch { failure = true } } }
}

struct WorkshopPage: View {
    let model: AppModel
    @State private var options: WorkshopTool?
    var body: some View {
        @Bindable var settings = model.settings
        Text(tr("workshop.hint")).font(.system(size: 13)).foregroundStyle(Theme.secondary)
        VStack(spacing: 8) {
            ForEach(WorkshopTool.allCases) { tool in
                let isOn = !settings.value.workshop.disabled.contains(tool)
                HStack(spacing: 14) {
                    Toggle(isOn: Binding(get: { isOn }, set: { if $0 { settings.value.workshop.disabled.remove(tool) } else { settings.value.workshop.disabled.insert(tool) } })) { EmptyView() }.toggleStyle(PrismCheckStyle()).accessibilityLabel(tool.title)
                    Badge(symbol: tool.symbol, color: tool.color, size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tool.title).font(.system(size: 13, weight: .medium))
                        Text(tool.summary).font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if [.pdfFilter, .fileCutter, .ipCamera].contains(tool) {
                        IconButton(title: tr("workshop.options"), symbol: "gearshape") { options = tool }
                            .popover(isPresented: Binding(get: { options == tool }, set: { if !$0 { options = nil } }), arrowEdge: .trailing) { defaults(tool).padding(16).frame(width: 380).background(Theme.surface).prismatic() }
                    }
                }
                .padding(13).card().opacity(isOn ? 1 : 0.6)
            }
        }
    }
    @ViewBuilder private func defaults(_ tool: WorkshopTool) -> some View {
        @Bindable var settings = model.settings
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("workshop.defaults")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            switch tool {
            case .pdfFilter: PDFOptionsView(options: $settings.value.workshop.pdf)
            case .fileCutter: CutterModeView(options: $settings.value.workshop.cutter)
            default: FrameRateView(fps: $settings.value.workshop.ipCamera.fps)
            }
        }
    }
}

struct EngineCard: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Badge(symbol: "cpu", color: model.center.engine == nil ? Theme.amberInk : Theme.success, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    switch model.center.engineState {
                    case .checking: Text(tr("engine.checking")).font(.system(size: 14, weight: .medium))
                    case .ready(let engine):
                        Text(verbatim: "FFmpeg \(engine.capabilities.version)").font(.system(size: 14, weight: .medium)).monospacedDigit()
                        Text(tr("engine.source.\(engine.source.rawValue)") + " · " + engine.ffmpeg.abbreviatedPath).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    case .missing:
                        Text(tr("engine.missing.title")).font(.system(size: 14, weight: .medium))
                        Text(tr("engine.missing")).font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    case .broken(let path):
                        Text(tr("engine.broken.title")).font(.system(size: 14, weight: .medium))
                        Text(tr("engine.broken", path.abbreviatedPath)).font(.system(size: 11)).foregroundStyle(Theme.amberInk).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button(tr("engine.again")) { Task { await model.center.findEngine() } }.buttonStyle(QuietButtonStyle()).disabled(model.center.engineState == .checking)
            }
            if let engine = model.center.engine {
                FlowLayout(spacing: 6) {
                    ForEach(EngineCapabilities.Feature.allCases, id: \.self) { feature in
                        let has = engine.capabilities.supports(feature)
                        Pill(text: tr("feature.\(feature.rawValue)"), symbol: has ? "checkmark" : "minus", color: has ? Theme.success : Theme.secondary)
                    }
                }
            }
            if let progress = model.installation {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressBar(fraction: progress, isIndeterminate: model.installsWithBrew)
                    Text(tr(model.installsWithBrew ? "engine.installing.brew" : "engine.installing")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            } else if model.center.engine == nil, model.center.engineState != .checking {
                HStack(spacing: 8) {
                    if EngineLocator.brew != nil { Button(tr("engine.brew.install")) { model.install("ffmpeg") }.buttonStyle(BrandButtonStyle()) }
                    Button(tr("engine.managed.install")) { model.install() }.buttonStyle(QuietButtonStyle())
                }
            }
            if let error = model.installationError { Notice(text: error) }
        }
        .padding(16).card()
    }
}

struct EnginesPage: View {
    let model: AppModel
    var body: some View {
        @Bindable var settings = model.settings
        EngineCard(model: model)
        if let engine = model.center.engine, !engine.capabilities.canBurnSubtitles || !engine.capabilities.supports(.webP) {
            Notice(text: tr("engine.limited")) { if EngineLocator.brew != nil { Button(tr("engine.full")) { model.install("ffmpeg-full") }.buttonStyle(QuietButtonStyle()).disabled(model.installation != nil) } }
        }
        SettingsGroup {
            if let engine = model.center.engine { SettingsRow("engine.probe", title: "ffprobe \(engine.probeVersion)") { Text(engine.ffprobe.abbreviatedPath).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle) } }
            pathRow("engine.path", $settings.value.engine.ffmpegPath)
            pathRow("engine.probePath", $settings.value.engine.ffprobePath)
        }
        SettingsGroup(title: tr("engine.title")) {
            SettingsRow("engine.brew", caption: "engine.brew.hint") {
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("brew install ffmpeg", forType: .string); model.show(tr("toast.copied"), symbol: "doc.on.doc") } label: { Label { Text(verbatim: "brew install ffmpeg") } icon: { Image(systemName: "doc.on.doc") } }.buttonStyle(QuietButtonStyle())
            }
            SettingsRow("engine.managed", caption: "engine.managed.hint") {
                HStack(spacing: 8) {
                    if model.center.engine?.source == .managed { Button(tr("engine.managed.remove")) { model.removeManaged() }.buttonStyle(QuietButtonStyle(color: Theme.bronze, fill: Theme.bronzeWash)) }
                    else { Button(tr("engine.managed.install")) { model.install() }.buttonStyle(QuietButtonStyle()).disabled(model.installation != nil) }
                    IconButton(title: tr("engine.managed.about"), symbol: "arrow.up.right") { NSWorkspace.shared.open(Links.staticBuild) }
                }
            }
        }
    }
    private func pathRow(_ key: String, _ path: Binding<String>) -> some View {
        SettingsRow(key, caption: path.wrappedValue.isEmpty ? "engine.automatic" : nil) {
            HStack(spacing: 8) {
                if !path.wrappedValue.isEmpty {
                    Text(path.wrappedValue).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
                    Button(tr("engine.useAutomatic")) { path.wrappedValue = "" }.buttonStyle(QuietButtonStyle())
                }
                Button(tr("common.choose")) { if let url = Panels.file() { path.wrappedValue = url.filePath.abbreviatedPath } }.buttonStyle(QuietButtonStyle())
            }
        }
    }
}

/// Lines up small views and starts a new line when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(bounds.width, subviews).points.enumerated() { subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified) }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
}

struct PrivacyPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: tr("privacy.title"), subtitle: tr("privacy.text"), symbol: "hand.raised", color: Theme.success)
            ForEach(["privacy.local", "privacy.nothing", "privacy.network", "privacy.history"], id: \.self) { key in
                Label { Text(tr(key)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.success) }
            }
            HStack(spacing: 8) {
                Button(tr("about.repository")) { NSWorkspace.shared.open(Links.repository) }.buttonStyle(QuietButtonStyle())
                Button(tr("privacy.more")) { NSWorkspace.shared.open(Links.privacy) }.buttonStyle(QuietButtonStyle())
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

struct AdvancedPage: View {
    let model: AppModel
    var body: some View {
        @Bindable var settings = model.settings
        SettingsGroup(title: tr("group.workflow")) {
            SwitchRow("advanced.recursive", isOn: $settings.value.advanced.recursesFolders)
            SwitchRow("advanced.subfolders", caption: "advanced.subfolders.hint", isOn: $settings.value.advanced.keepsSubfolders)
            SwitchRow("advanced.trashOriginal", caption: "advanced.trash.hint", isWarning: true, isOn: $settings.value.advanced.trashesOriginal)
            SwitchRow("advanced.trashSubtitles", caption: "advanced.trash.hint", isWarning: true, isOn: $settings.value.advanced.trashesSubtitles)
            SwitchRow("advanced.startWorkshop", isOn: $settings.value.advanced.startsWorkshop)
            SwitchRow("advanced.startExternal", caption: "advanced.startExternal.hint", isOn: $settings.value.advanced.startsExternal)
            SwitchRow("advanced.thumbnails", isOn: $settings.value.advanced.hidesThumbnails)
        }
        SettingsGroup(title: tr("group.metadata")) {
            SwitchRow("advanced.creationDate", isOn: $settings.value.advanced.keepsCreationDate)
            SwitchRow("advanced.modificationDate", isOn: $settings.value.advanced.keepsModificationDate)
            SwitchRow("advanced.cover", isOn: $settings.value.advanced.makesCoverFromVideo)
        }
    }
}

struct UpdatesPage: View {
    let model: AppModel
    var body: some View {
        @Bindable var settings = model.settings
        SettingsGroup {
            SettingsRow("updates.check", title: tr("about.version", UpdateChecker.version), caption: status) {
                HStack(spacing: 8) {
                    if model.updates.state == .checking { ProgressView().controlSize(.small) }
                    if case .available(let release) = model.updates.state { download(release) }
                    Button(tr("updates.check")) { model.checkForUpdates() }.buttonStyle(QuietButtonStyle()).disabled(model.updates.state == .checking)
                }
            }
            SwitchRow("updates.auto", caption: "updates.auto.hint", isOn: $settings.value.updates.checks)
            SwitchRow("updates.download", caption: "updates.download.hint", isOn: $settings.value.updates.downloads).disabled(!settings.value.updates.checks).opacity(settings.value.updates.checks ? 1 : 0.5)
        }
        SettingsGroup { SettingsRow("updates.brew", caption: "updates.brew.hint") { Text(verbatim: "brew upgrade --cask recoden").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled) } }
    }
    private var status: String? {
        switch model.updates.state {
        case .idle, .checking: nil
        case .upToDate: "updates.current"
        case .available: "updates.available"
        case .failed: "updates.failed"
        }
    }
    @ViewBuilder private func download(_ release: UpdateChecker.Release) -> some View {
        switch model.updates.download {
        case .none: Button(release.version) { NSWorkspace.shared.open(release.page) }.buttonStyle(BrandButtonStyle())
            if release.disk != nil { Button(tr("updates.get")) { Task { await model.updates.fetch(release) } }.buttonStyle(QuietButtonStyle()) }
        case .running(let fraction): ProgressBar(fraction: fraction).frame(width: 90)
        case .done(let file): Button(tr("job.reveal")) { model.reveal([file]) }.buttonStyle(BrandButtonStyle())
        case .failed: Button(tr("updates.page")) { NSWorkspace.shared.open(release.page) }.buttonStyle(QuietButtonStyle())
        }
    }
}

struct DebugPage: View {
    let model: AppModel
    @State var file: URL?
    @State var media: MediaInfo?
    @State private var json = ""
    @State private var failure: String?
    @State private var showsJSON = false

    var body: some View {
        SettingsGroup { SettingsRow("debug.title") { Button(tr("debug.choose")) { if let url = Panels.file() { load(url) } }.buttonStyle(BrandButtonStyle()).disabled(model.center.engine == nil) } }
        if let failure { Notice(text: failure) }
        if let file, let media {
            HStack {
                Text(file.lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Spacer()
                Segments(values: [false, true], selection: $showsJSON) { tr($0 ? "debug.json" : "debug.cards") }
                Button(tr("debug.copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(showsJSON ? json : report, forType: .string); model.show(tr("toast.copied"), symbol: "doc.on.doc") }.buttonStyle(QuietButtonStyle())
                Button(tr("debug.export")) { Panels.save(Data(showsJSON ? json.utf8 : report.utf8), name: file.deletingPathExtension().lastPathComponent + (showsJSON ? ".json" : ".txt")) }.buttonStyle(QuietButtonStyle())
            }
            if showsJSON { Text(json).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled).padding(14).frame(maxWidth: .infinity, alignment: .leading).card() }
            else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(cards(media), id: \.0) { title, symbol, color, rows in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 9) { Badge(symbol: symbol, color: color, size: 28); Text(title).font(.system(size: 13, weight: .medium)) }
                            ForEach(rows, id: \.0) { row in HStack(alignment: .firstTextBaseline) { Text(row.0).foregroundStyle(Theme.secondary); Spacer(); Text(row.1).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled) }.font(.system(size: 12)) }
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .topLeading).card()
                    }
                }
            }
        }
    }

    private func load(_ url: URL) {
        guard let engine = model.center.engine else { return }
        Task {
            do { let data = try await engine.probeJSON(url); media = try MediaInfo(json: data); json = String(decoding: data, as: UTF8.self); file = url; failure = nil }
            catch { media = nil; failure = (error as? Issue).map(text) ?? error.localizedDescription }
        }
    }

    private func cards(_ media: MediaInfo) -> [(String, String, Color, [(String, String)])] {
        var result: [(String, String, Color, [(String, String)])] = [(tr("debug.container"), "shippingbox", Theme.brand, [(tr("debug.format"), media.format), (tr("debug.duration"), Format.clock(media.duration)), (tr("debug.size"), Format.bytes(media.size)), (tr("debug.bitRate"), media.bitRate.map(Format.bitRate) ?? "–")])]
        for stream in media.streams {
            var rows = [(tr("debug.codec"), stream.codec.uppercased() + (stream.profile.map { " · \($0)" } ?? ""))]
            let number = "#\(stream.index) "
            switch stream.kind {
            case .video:
                if let width = stream.width, let height = stream.height { rows.append((tr("debug.resolution"), "\(width)×\(height)")) }
                if let fps = stream.fps, !stream.isCover { rows.append((tr("debug.fps"), Format.fps(fps))) }
                if let pixel = stream.pixelFormat { rows.append((tr("debug.pixel"), pixel + (stream.isHDR ? " · HDR" : ""))) }
            case .audio:
                if let rate = stream.sampleRate { rows.append((tr("debug.sampleRate"), String(format: "%.1f kHz", Double(rate) / 1000))) }
                if let channels = stream.channels { rows.append((tr("debug.channels"), stream.channelLayout ?? "\(channels)")) }
            default: break
            }
            if let rate = stream.bitRate { rows.append((tr("debug.bitRate"), Format.bitRate(rate))) }
            if let language = stream.language { rows.append((tr("debug.language"), languageName(language))) }
            let (title, symbol, color): (String, String, Color) = switch stream.kind {
            case .video: (stream.isCover ? tr("debug.cover") : tr("debug.video"), stream.isCover ? "photo" : "film", stream.isCover ? Theme.image : Theme.active)
            case .audio: (tr("debug.audio"), "waveform", Theme.success)
            case .subtitle: (tr("debug.subtitle"), "captions.bubble", Theme.image)
            default: (tr("debug.data"), "tray", Theme.document)
            }
            result.append((number + title, symbol, color, rows))
        }
        if !media.chapters.isEmpty { result.append((tr("debug.chapters", media.chapters.count), "list.bullet", Theme.document, media.chapters.prefix(12).enumerated().map { ("\($0.offset + 1). " + ($0.element.title ?? "–"), Format.clock($0.element.start)) })) }
        return result
    }
    private var report: String { (file?.lastPathComponent ?? "") + "\n\n" + (media.map(cards) ?? []).map { card in card.0 + "\n" + card.3.map { "  \($0.0): \($0.1)" }.joined(separator: "\n") }.joined(separator: "\n\n") }
}

struct DonationPage: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cup.and.saucer").font(.system(size: 40, weight: .light)).foregroundStyle(Theme.brand)
                .frame(width: 108, height: 108).background { Circle().fill(Theme.prism).opacity(0.14) }.overlay(Circle().strokeBorder(Theme.prism.opacity(0.5), lineWidth: 1))
            Text(tr("donate.title")).font(.system(size: 18, weight: .semibold))
            Text(tr("donate.hint")).font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 10) {
                Button { NSWorkspace.shared.open(Links.sponsors) } label: { Label(tr("donate.sponsor"), systemImage: "arrow.up.right") }.buttonStyle(BrandButtonStyle())
                Button { NSWorkspace.shared.open(Links.donation) } label: { Label(tr("donate.action"), systemImage: "arrow.up.right") }.buttonStyle(QuietButtonStyle())
            }
            Text(verbatim: "github.com/sponsors/dbarobin · ko-fi.com/robinwen").font(.system(size: 12)).foregroundStyle(Theme.secondary).textSelection(.enabled)
            SettingsGroup(title: tr("donate.other")) {
                SettingsRow("donate.star", caption: "donate.star.hint") { Button(tr("about.repository")) { NSWorkspace.shared.open(Links.repository) }.buttonStyle(QuietButtonStyle()) }
                SettingsRow("donate.report", caption: "donate.report.hint") { Button(tr("about.feedback")) { NSWorkspace.shared.open(Links.issues) }.buttonStyle(QuietButtonStyle()) }
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity).padding(.top, 12)
    }
}

struct AboutPage: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 108, height: 108).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "Recoden").font(.system(size: 26, weight: .semibold))
                Text(tr("about.version", UpdateChecker.version)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.secondary)
            }
            .padding(.top, 6)
            Text(tr("about.meaning")).font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 4).padding(.bottom, 22)
            SettingsGroup {
                SettingsRow("about.repository", caption: "about.repository.hint") { Button { NSWorkspace.shared.open(Links.repository) } label: { Image(systemName: "arrow.up.right") }.buttonStyle(QuietButtonStyle()) }
                SettingsRow("about.license", caption: "about.license.hint") { Button { NSWorkspace.shared.open(Links.license) } label: { Image(systemName: "arrow.up.right") }.buttonStyle(QuietButtonStyle()) }
                SettingsRow("about.ffmpeg", caption: "about.ffmpeg.hint") { Button { NSWorkspace.shared.open(Links.ffmpeg) } label: { Image(systemName: "arrow.up.right") }.buttonStyle(QuietButtonStyle()) }
                SettingsRow("about.privacy", caption: "about.privacy.hint") { Image(systemName: "hand.raised").foregroundStyle(Theme.success) }
            }
            Text(verbatim: "Copyright © 2026 Robin Wen").font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.top, 18)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: History

struct HistoryPage: View {
    let model: AppModel
    var body: some View {
        @Bindable var settings = model.settings
        SettingsGroup {
            SettingsRow("history.items") { Choice(label: tr("history.items"), values: [100, 500, 2000, 0], selection: $settings.value.history.maxItems) { $0 == 0 ? tr("history.unlimited") : "\($0)" } }
            SettingsRow("history.days") { Choice(label: tr("history.days"), values: [7, 30, 90, 365, 0], selection: $settings.value.history.maxDays) { $0 == 0 ? tr("history.unlimited") : tr("history.dayCount", $0) } }
        }
        HistoryList(model: model)
    }
}

struct HistoryWindow: View {
    let model: AppModel
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16) { Text(tr("settings.history")).font(.system(size: 20, weight: .semibold)); HistoryList(model: model) }.padding(24).padding(.top, 20) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background).ignoresSafeArea(edges: .top).prismatic()
    }
}

struct HistoryList: View {
    enum Filter: String, CaseIterable { case all, completed, failed }
    let model: AppModel
    @State private var entries: [HistoryEntry] = []
    @State private var search = ""
    @State private var filter = Filter.all
    @State private var asksToClear = false

    private var shown: [HistoryEntry] { entries.filter { (filter == .all || $0.status.rawValue == filter.rawValue) && (search.isEmpty || $0.source.lastPathComponent.localizedCaseInsensitiveContains(search) || title($0).localizedCaseInsensitiveContains(search)) } }
    private var saved: Int64 { entries.reduce(0) { $0 + ($1.savings != nil ? $1.sourceBytes - $1.outputBytes : 0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextInput(title: tr("history.search"), text: $search, prompt: tr("history.search")).frame(width: 220)
                Segments(values: Filter.allCases, selection: $filter) { tr("history.filter.\($0.rawValue)") }
                Spacer()
                if asksToClear {
                    Button(tr("common.cancel")) { asksToClear = false }.buttonStyle(QuietButtonStyle())
                    Button(tr("history.clear.confirm")) { try? model.center.history?.clear(); asksToClear = false; load() }.buttonStyle(QuietButtonStyle(color: Theme.bronze, fill: Theme.bronzeWash))
                } else { Button(tr("history.clear")) { asksToClear = true }.buttonStyle(QuietButtonStyle()).disabled(entries.isEmpty) }
            }
            if saved > 1_000_000 { Label(tr("history.saved", Format.bytes(saved)), systemImage: "leaf").font(.system(size: 12)).foregroundStyle(Theme.success) }
            if shown.isEmpty {
                VStack(spacing: 10) { Image(systemName: "clock").font(.system(size: 30, weight: .light)); Text(tr(entries.isEmpty ? "history.empty" : "history.noMatch")).font(.system(size: 13)) }.foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(.vertical, 60)
            }
            LazyVStack(spacing: 6) { ForEach(shown) { row($0) } }
        }
        .onAppear(perform: load)
        .onChange(of: model.center.historyVersion) { load() }
    }

    private func load() { entries = (try? model.center.history?.all()) ?? [] }
    private func title(_ entry: HistoryEntry) -> String { switch entry.action { case .convert(let preset): name(of: preset); case .tool(let request): request.tool.title } }
    private func color(_ entry: HistoryEntry) -> Color { switch entry.action { case .convert(let preset): preset.kind.media.color; case .tool(let request): request.tool.color } }

    private func row(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            Badge(symbol: entry.status.symbol, color: entry.status.color, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) { Text(entry.source.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle); Pill(text: title(entry), color: color(entry)).layoutPriority(1) }
                HStack(spacing: 6) {
                    Text(entry.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.shared.locale)))
                    if entry.status == .completed { Text(verbatim: "· \(Format.bytes(entry.sourceBytes)) → \(Format.bytes(entry.outputBytes)) · \(Format.clock(entry.duration))") } else if let issue = entry.issue { Text("· " + tr("issue.\(issue.code.rawValue)")).foregroundStyle(Theme.amberInk) }
                }
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let savings = entry.savings, abs(savings) >= 0.01 { Text(verbatim: (savings > 0 ? "−" : "+") + "\(Int((abs(savings) * 100).rounded()))%").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(savings > 0 ? Theme.success : Theme.secondary) }
            IconButton(title: tr("job.reveal"), symbol: "folder") { model.reveal(entry.outputs.isEmpty ? [entry.source] : entry.outputs) }
            IconButton(title: tr("history.again"), symbol: "arrow.clockwise") { model.again(entry) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).card()
    }
}
