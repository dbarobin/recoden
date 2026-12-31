import AppKit
import RecodenCore
import RecodenEngine
import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            // Under a toolbar, macOS puts an invisible layer over the top of a scroll view, and it takes the
            // clicks of everything drawn before it. These two have to stay in front of the list.
            Group {
                TopBar(model: model)
                if model.center.engineState != .checking, model.center.engine == nil { EngineNotice(model: model).padding(.horizontal, 20).padding(.bottom, 10) }
            }
            .zIndex(1)
            HStack(spacing: 0) {
                Group { if model.center.jobs.isEmpty { EmptyCanvas(model: model, isTargeted: isTargeted) } else { QueueView(model: model) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.showsWorkshop { WorkshopDrawer(model: model).transition(.move(edge: .trailing).combined(with: .opacity)) }
            }
            BottomBar(model: model)
        }
        .background { Backdrop() }
        .overlay { if isTargeted, !model.center.jobs.isEmpty { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.active, style: StrokeStyle(lineWidth: 2, dash: [8, 6])).padding(8).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { ToastView(toast: model.toast).padding(.bottom, 62) }
        .ignoresSafeArea(edges: .top)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.accept(files)
            return true
        } isTargeted: { targeted in withAnimation(Theme.spring) { isTargeted = targeted } }
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .onboarding: OnboardingView(model: model)
                case .tool(let tool, let files): ToolSheet(model: model, tool: tool, files: files)
                case .diagnostics(let id): DiagnosticsSheet(model: model, id: id)
                case .sleep: SleepSheet(model: model)
                case .guide: GuideSheet(model: model)
                }
            }
            .background(Theme.background).prismatic()
        }
        .environment(\.reducesTransparency, model.settings.value.general.reducesTransparency)
        .prismatic()
    }
}

/// The window's ground: a breath of prism light from above, no more.
private struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Theme.background.overlay(alignment: .top) {
            LinearGradient(colors: [Theme.image, Theme.brand, Theme.active, Theme.success], startPoint: .leading, endPoint: .trailing)
                .opacity(scheme == .dark ? 0.13 : 0.10).frame(height: 190).mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
        }
        .ignoresSafeArea()
    }
}

private struct ToastView: View {
    let toast: Toast?
    var body: some View {
        if let toast {
            HStack(spacing: 8) {
                Image(systemName: toast.symbol).foregroundStyle(toast.isWarning ? Theme.amberInk : Theme.success)
                Text(toast.text).font(.system(size: 13)).lineLimit(3)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).glass().clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5)).shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .frame(maxWidth: 520)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: Bars

private struct TopBar: View {
    @Bindable var model: AppModel
    @State private var showsPresets = false

    private var isRunning: Bool { model.center.jobs.contains { $0.status == .running } }
    private var canStart: Bool { model.center.jobs.contains { $0.status == .waiting || $0.status == .paused } }

    var body: some View {
        HStack(spacing: 12) {
            Button { showsPresets.toggle() } label: {
                HStack(spacing: 8) {
                    if let target = model.active {
                        Image(systemName: target.symbol).foregroundStyle(target.color)
                        Text(target.title).fontWeight(.medium).lineLimit(1)
                        if case .preset(let preset) = target, !preset.isBuiltIn || !preset.name.isEmpty { Text(preset.formatTitle).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1) }
                    } else { Text(tr("main.noPreset")) }
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
                .font(.system(size: 13)).padding(.horizontal, 14).frame(height: 32)
                .background(Theme.surface, in: Capsule()).overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).accessibilityLabel(tr("main.preset")).accessibilityValue(model.active?.title ?? "")
            .popover(isPresented: $showsPresets, arrowEdge: .bottom) { PresetMenu(model: model) { model.choose($0); showsPresets = false }.prismatic() }
            Spacer()
            if isRunning { Button { model.center.pauseAll() } label: { Label(tr("main.pause"), systemImage: "pause.fill") }.buttonStyle(QuietButtonStyle()) }
            if !isRunning || canStart {
                Button { model.center.startAll() } label: { Label(tr("main.start"), systemImage: "play.fill") }.buttonStyle(BrandButtonStyle()).disabled(!canStart)
            }
        }
        // The window's own buttons sit at the left.
        .padding(.leading, 92).padding(.trailing, 16).frame(height: 52)
    }
}

struct PresetMenu: View {
    @Bindable var model: AppModel
    var accepts: MediaKind?
    var current: String?
    let choose: (Target) -> Void

    private var targets: [Target] { model.targets.filter { target in accepts.map { kind in model.presets(of: target).contains { $0.accepts(kind) } } ?? true } }

    var body: some View {
        VStack(spacing: 0) {
            if accepts == nil { Segments(values: PresetFilter.allCases, selection: $model.filter) { tr("filter.\($0.rawValue)") }.padding(10) }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(targets) { target in MenuRow(model: model, target: target, isCurrent: target.id == (current ?? model.active?.id)) { choose(target) } }
                    if targets.isEmpty { Text(tr("main.noPresetHere")).font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(24) }
                }
                .padding(.horizontal, 8).padding(.vertical, accepts == nil ? 0 : 8)
            }
            .frame(maxHeight: 380)
            Divider().overlay(Theme.border).padding(.top, 6)
            Button { model.openSettings(.presets) } label: { Label(tr("main.editPresets"), systemImage: "slider.horizontal.3").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.brand).padding(12)
        }
        .frame(width: 330)
        .background(Theme.surface)
    }

    private struct MenuRow: View {
        let model: AppModel, target: Target, isCurrent: Bool
        let action: () -> Void
        @State private var isHovering = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: target.symbol).foregroundStyle(target.color).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.title).font(.system(size: 13)).lineLimit(1)
                        Text(detail).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer()
                    if model.presets(of: target).contains(where: { !model.missing($0).isEmpty }) { Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Theme.amberInk).help(tr("preset.missing")) }
                    if isCurrent { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.brand) }
                }
                .padding(.horizontal, 10).frame(height: 40)
                .background(Theme.ink.opacity(isHovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { isHovering = $0 }
        }
        private var detail: String {
            switch target {
            case .preset(let preset): preset.formatTitle + (preset.video.size.map { preset.kind == .video ? " · \($0.title)" : "" } ?? "")
            case .group: model.presets(of: target).map { name(of: $0) }.joined(separator: " + ")
            }
        }
    }
}

private struct BottomBar: View {
    @Bindable var model: AppModel

    private var summary: String {
        let jobs = model.center.jobs
        guard !jobs.isEmpty else { return tr("main.empty") }
        func count(_ statuses: JobStatus...) -> Int { jobs.count { statuses.contains($0.status) } }
        var parts: [String] = []
        if count(.running) > 0 { parts.append(tr("count.running", count(.running))) }
        if count(.paused) > 0 { parts.append(tr("count.paused", count(.paused))) }
        if count(.waiting) > 0 { parts.append(tr("count.waiting", count(.waiting))) }
        if count(.completed) > 0 { parts.append(tr("count.completed", count(.completed))) }
        if count(.failed) > 0 { parts.append(tr("count.failed", count(.failed))) }
        return parts.isEmpty ? tr("count.cancelled", count(.cancelled)) : parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack {
            HStack(spacing: 6) {
                IconButton(title: tr("main.add"), symbol: "plus", size: 30) { model.accept(Panels.files(folders: true)) }
                Button { withAnimation(Theme.spring) { model.showsWorkshop.toggle() } } label: {
                    Label(tr("main.workshop"), systemImage: "hammer").font(.system(size: 12, weight: .medium)).foregroundStyle(model.showsWorkshop ? Theme.brand : Theme.secondary)
                        .padding(.horizontal, 11).frame(height: 28).background(model.showsWorkshop ? Theme.brand.opacity(0.14) : .clear, in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityAddTraits(model.showsWorkshop ? .isSelected : [])
                Spacer()
                if !model.center.jobs.isEmpty { IconButton(title: tr("main.clear"), symbol: "xmark.bin", size: 30) { withAnimation(Theme.spring) { model.center.clear() }; model.selection = [] } }
                IconButton(title: tr("main.history"), symbol: "clock.arrow.circlepath", size: 30) { model.openHistory() }
                IconButton(title: tr("main.settings"), symbol: "gearshape", size: 30) { model.openSettings(model.settingsPage) }
                IconButton(title: tr("main.guide"), symbol: "questionmark.circle", size: 30) { model.sheet = .guide }
            }
            Text(summary).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.secondary).contentTransition(.numericText()).animation(Theme.spring, value: summary)
        }
        .padding(.horizontal, 12).frame(height: 48).glass()
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
    }
}

private struct EngineNotice: View {
    let model: AppModel
    var body: some View {
        Notice(text: { if case .broken(let path) = model.center.engineState { tr("engine.broken", path.abbreviatedPath) } else { tr("engine.missing") } }()) {
            if model.installation != nil { ProgressView().controlSize(.small) }
            Button(tr("engine.setUp")) { model.openSettings(.engines) }.buttonStyle(QuietButtonStyle())
        }
    }
}

// MARK: Empty

/// Light around the mark that fades out before its edge.
private struct Halo: View {
    var body: some View { Rectangle().fill(Theme.prism).opacity(0.5).mask(RadialGradient(colors: [.black, .black.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 170)).allowsHitTesting(false) }
}

private struct EmptyCanvas: View {
    let model: AppModel
    let isTargeted: Bool
    @State private var isBreathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { model.accept(Panels.files(folders: true)) } label: {
            VStack(spacing: 18) {
                PrismMark(isLit: isTargeted).frame(width: 190, height: 150)
                    .background { Halo().frame(width: 420, height: 420).opacity(isTargeted ? 1 : isBreathing ? 0.62 : 0.36) }
                    .scaleEffect(isTargeted ? 1.07 : 1)
                VStack(spacing: 7) {
                    Text(tr(isTargeted ? "main.dropNow" : "main.drop")).font(.system(size: 17, weight: .medium)).contentTransition(.opacity)
                    Text(tr("main.dropHint")).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.active.opacity(isTargeted ? 0.06 : 0)) }
            .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(isTargeted ? Theme.active : Theme.border, style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [9, 7])) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(20)
        .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { isBreathing = true } } }
    }
}

// MARK: Queue

private struct QueueView: View {
    @Bindable var model: AppModel
    var body: some View {
        ScrollView {
            if model.settings.value.general.displayMode == .grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 236, maximum: 340), spacing: 14)], spacing: 14) { ForEach(model.center.jobs) { JobCard(model: model, job: $0, isList: false) } }.padding(20)
            } else {
                LazyVStack(spacing: 8) { ForEach(model.center.jobs) { JobCard(model: model, job: $0, isList: true) } }.padding(20)
            }
        }
        .background { Color.clear.contentShape(Rectangle()).onTapGesture { model.selection = [] } }
    }
}

struct JobCard: View {
    let model: AppModel
    let job: Job
    let isList: Bool
    @State private var isHovering = false
    @State private var showsPresets = false

    private var isSelected: Bool { model.selection.contains(job.id) }
    private var color: Color { job.preset?.kind.media.color ?? job.tool?.tool.color ?? job.kind.color }
    private var missing: MissingPiece? { job.status == .waiting ? job.preset.flatMap { model.center.engineState == .checking ? nil : $0.missing(in: model.center.engine?.capabilities, media: job.media, hasSubtitles: !job.sidecars.isEmpty || job.media?.subtitles.isEmpty == false).first } : nil }

    var body: some View {
        Group { if isList { row } else { card } }
            .card(selected: isSelected)
            .shadow(color: .black.opacity(isHovering ? 0.10 : 0.035), radius: isHovering ? 10 : 3, y: isHovering ? 4 : 1)
            .contentShape(Rectangle())
            .onTapGesture { model.select(job.id, NSEvent.modifierFlags) }
            .onHover { hovering in withAnimation(.easeOut(duration: 0.15)) { isHovering = hovering } }
            .contextMenu { menu }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(job.source.lastPathComponent)
            .accessibilityValue(job.status.title)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture.frame(height: 128).frame(maxWidth: .infinity).clipped()
                .overlay(alignment: .topTrailing) { if isHovering { actions.padding(3).glass().clipShape(Capsule()).padding(8) } }
                .overlay(alignment: .bottomTrailing) { if let media = job.media, media.duration > 0 { Text(Format.clock(media.duration)).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 6).frame(height: 17).background(.black.opacity(0.55), in: Capsule()).padding(8) } }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.cardRadius, topTrailingRadius: Theme.cardRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                title
                flow
                state
            }
            .padding(12).frame(height: 116, alignment: .top)
        }
    }

    private var row: some View {
        HStack(spacing: 14) {
            picture.frame(width: 84, height: 52).clipShape(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) { title; flow.layoutPriority(1); Spacer(minLength: 0) }
                state
            }
            actions.opacity(isHovering || isSelected ? 1 : 0.35)
        }
        .padding(11)
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(job.source.lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle).help(job.source.filePath.abbreviatedPath)
            if !job.sidecars.isEmpty { Image(systemName: "captions.bubble").font(.system(size: 11)).foregroundStyle(Theme.image).help(tr("job.subtitles") + "\n" + job.sidecars.map { $0.url.lastPathComponent }.joined(separator: "\n")) }
        }
    }

    private var picture: some View {
        ZStack {
            LinearGradient(colors: [job.kind.color.opacity(0.22), job.kind.color.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if !model.settings.value.advanced.hidesThumbnails, let image = model.thumbnails[job.source] {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else { Image(systemName: job.kind.symbol).font(.system(size: isList ? 20 : 34)).foregroundStyle(job.kind.color).drawingGroup() }
        }
        .accessibilityHidden(true)
    }

    /// Source format → what it becomes.
    private var flow: some View {
        HStack(spacing: 6) {
            Text(job.source.pathExtension.uppercased()).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
            Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
            if let preset = job.preset {
                Button { showsPresets.toggle() } label: {
                    HStack(spacing: 4) { Text(name(of: preset)); if job.status == .waiting { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)) } }.modifier(FlowPill(color: color))
                }
                .buttonStyle(.plain).allowsHitTesting(job.status == .waiting)
                .popover(isPresented: $showsPresets, arrowEdge: .bottom) { PresetMenu(model: model, accepts: job.kind, current: preset.id) { target in if case .preset(let preset) = target { model.center.setPreset(preset, for: job.id) }; showsPresets = false }.prismatic() }
            } else if let tool = job.tool?.tool { HStack(spacing: 4) { Image(systemName: tool.symbol).font(.system(size: 9)); Text(tool.title) }.modifier(FlowPill(color: color)) }
            if let size = job.preset?.kind == .video ? job.preset?.video.size : nil { Text(size.title).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1) }
        }
        .lineLimit(1)
    }
    private struct FlowPill: ViewModifier {
        let color: Color
        func body(content: Content) -> some View { content.font(.system(size: 11, weight: .medium)).foregroundStyle(color).padding(.horizontal, 8).frame(height: 19).background(color.opacity(0.12), in: Capsule()).contentShape(Capsule()) }
    }

    @ViewBuilder private var state: some View {
        switch job.status {
        case .running, .paused:
            VStack(alignment: .leading, spacing: 5) {
                ProgressBar(fraction: job.fraction ?? 0, color: job.status == .paused ? Theme.amber : Theme.active, isIndeterminate: job.isIndeterminate)
                HStack(spacing: 8) {
                    Text(job.fraction.map(Format.percent) ?? tr("status.running")).fontWeight(.medium).foregroundStyle(job.status.color)
                    if job.status == .paused { Text(tr("status.paused")) }
                    if let fps = job.fps { Text(verbatim: "\(Int(fps)) fps") }
                    if let speed = job.speed { Text(Format.speed(speed)) }
                    if job.usedHardware { Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(Theme.active).help(tr("job.hardware")) }
                    Spacer(minLength: 0)
                    if let remaining = job.remaining { Text(tr("job.remaining", Format.clock(remaining))) }
                }
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1)
            }
        case .failed:
            HStack(spacing: 6) {
                Text(job.issue.map(text) ?? "").font(.system(size: 11)).foregroundStyle(Theme.amberInk).lineLimit(isList ? 1 : 2).help(job.issue.map(text) ?? "")
                Spacer(minLength: 0)
                Button(tr("job.why")) { model.sheet = .diagnostics(job.id) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.brand).fixedSize()
            }
        case .completed:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).symbolBounce(job.status)
                sizes
                if let saved = HistoryEntry(job).savings, saved > 0.005 { Pill(text: "−" + Format.percent(saved), color: Theme.success) }
                if let note = job.note { Image(systemName: "info.circle").foregroundStyle(Theme.amberInk).help(tr(note)) }
            }
            .font(.system(size: 11))
        case .waiting:
            if let missing { HStack(spacing: 5) { Image(systemName: "exclamationmark.triangle"); Text(text(of: Issue(missing))).lineLimit(isList ? 1 : 2) }.font(.system(size: 11)).foregroundStyle(Theme.amberInk).help(text(of: Issue(missing))) }
            else { HStack(spacing: 6) { sizes; if job.isReady { Text("· " + tr("job.queued")) } }.font(.system(size: 11)).foregroundStyle(Theme.secondary) }
        case .cancelled: Text(tr("status.cancelled")).font(.system(size: 11)).foregroundStyle(Theme.bronze)
        }
    }

    private var sizes: some View {
        let estimate = job.outputBytes.map(Format.bytes) ?? job.media.flatMap { media in job.preset.flatMap { CommandBuilder.estimatedBytes($0, media) } }.map { "≈ " + Format.bytes($0) }
        return Text(Format.bytes(job.sourceBytes) + (estimate.map { " → \($0)" } ?? "")).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            IconButton(title: tr("job.preview"), symbol: "eye", size: 24) { model.selection = [job.id]; model.preview([AppModel.previewFile(job)]) }
            IconButton(title: tr("job.reveal"), symbol: "folder", size: 24) { model.reveal(job) }
            switch job.status {
            case .running: IconButton(title: tr("main.pause"), symbol: "pause", size: 24) { model.center.pause(job.id) }
            case .paused: IconButton(title: tr("job.resume"), symbol: "play", size: 24) { model.center.resume(job.id) }
            case .waiting: IconButton(title: tr("job.start"), symbol: "play", size: 24) { model.center.start(job.id) }
            case .failed, .cancelled: IconButton(title: tr("job.retry"), symbol: "arrow.clockwise", size: 24, color: Theme.amberInk) { model.center.retry(job.id) }
            case .completed: EmptyView()
            }
            if job.status.isActive { IconButton(title: tr("job.cancel"), symbol: "stop", size: 24, color: Theme.bronze) { model.center.cancel(job.id) } }
            else { IconButton(title: tr("job.remove"), symbol: "xmark", size: 24, color: Theme.bronze) { withAnimation(Theme.spring) { model.center.remove(job.id) } } }
        }
    }

    @ViewBuilder private var menu: some View {
        Button(tr("job.preview")) { model.preview([AppModel.previewFile(job)]) }
        Button(tr("job.reveal")) { model.reveal(job) }
        if job.status.isFinished { Button(tr("job.retry")) { model.center.retry(job.id) } }
        Button(tr("job.details")) { model.sheet = .diagnostics(job.id) }
        Divider()
        Button(tr("job.remove")) { model.center.remove(job.id) }
    }
}

// MARK: Sheets

struct SheetHeader: View {
    let title: String
    var subtitle: String?
    let symbol: String
    var color = Theme.brand
    var body: some View {
        HStack(spacing: 14) {
            Badge(symbol: symbol, color: color, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .semibold))
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
    }
}

struct DiagnosticsSheet: View {
    @Bindable var model: AppModel
    let id: UUID
    @State private var showsLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let job = model.center.jobs.first(where: { $0.id == id }) {
                SheetHeader(title: job.source.lastPathComponent, subtitle: job.status.title, symbol: job.status.symbol, color: job.status.color)
                if let issue = job.issue {
                    Notice(text: text(of: issue) + "\n" + tr("remedy.\(issue.remedy.rawValue).hint")) {
                        Button(tr("remedy.\(issue.remedy.rawValue)")) { model.sheet = nil; model.apply(issue.remedy, to: job) }.buttonStyle(QuietButtonStyle())
                    }
                }
                if let note = job.note { Notice(text: tr(note), symbol: "info.circle") }
                DisclosureGroup(isExpanded: $showsLog) {
                    ScrollView { Text(job.log.isEmpty ? tr("log.empty") : job.log.joined(separator: "\n")).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
                        .frame(height: 230).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5)).padding(.top, 8)
                } label: { Text(tr("log.title")).font(.system(size: 13, weight: .medium)) }
                HStack {
                    Button(tr("log.copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(job.log.joined(separator: "\n"), forType: .string); model.show(tr("toast.copied"), symbol: "doc.on.doc") }.buttonStyle(QuietButtonStyle())
                    Spacer()
                    Button(tr("common.done")) { model.sheet = nil }.buttonStyle(BrandButtonStyle()).keyboardShortcut(.defaultAction)
                }
            } else { Button(tr("common.done")) { model.sheet = nil }.buttonStyle(BrandButtonStyle()) }
        }
        .padding(24).frame(width: 580)
    }
}

/// Time to change one's mind before the Mac goes to sleep.
struct SleepSheet: View {
    @Bindable var model: AppModel
    @State private var left = 30
    var body: some View {
        VStack(spacing: 14) {
            Badge(symbol: "moon.zzz", color: Theme.image, size: 56)
            Text(tr("sleep.title")).font(.system(size: 16, weight: .semibold))
            Text(tr("sleep.countdown", left)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.secondary).contentTransition(.numericText())
            Button(tr("sleep.cancel")) { model.sheet = nil }.buttonStyle(BrandButtonStyle()).keyboardShortcut(.cancelAction)
        }
        .padding(30).frame(width: 340)
        .task {
            while left > 0 { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }; withAnimation { left -= 1 } }
            model.sheet = nil
            SystemActions.sleep()
            if model.settings.value.finished.quits { try? await Task.sleep(for: .seconds(1)); NSApp.quitSoon() }
        }
    }
}

struct GuideSheet: View {
    @Bindable var model: AppModel
    private let keys = [("⌘O", "guide.add"), ("⌘↩", "guide.start"), ("⌘.", "guide.pause"), ("Space", "guide.preview"), ("⌫", "guide.remove"), ("⌘K", "guide.workshop"), ("⌘Y", "guide.history"), ("⌘,", "guide.settings")]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: tr("guide.title"), subtitle: tr("guide.text"), symbol: "questionmark.circle")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                ForEach(keys, id: \.1) { key, text in
                    HStack(spacing: 10) {
                        Text(verbatim: key).font(.system(size: 12, weight: .medium)).frame(minWidth: 44).frame(height: 24).background(Theme.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(tr(text)).font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                }
            }
            Text(tr("guide.finder")).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Button(tr("guide.welcome")) { model.sheet = .onboarding }.buttonStyle(QuietButtonStyle()); Spacer(); Button(tr("common.done")) { model.sheet = nil }.buttonStyle(BrandButtonStyle()).keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 500)
    }
}

struct OnboardingView: View {
    @Bindable var model: AppModel
    var body: some View {
        @Bindable var settings = model.settings
        VStack(spacing: 20) {
            PrismMark(isLit: true).frame(width: 150, height: 112).background { Halo().frame(width: 330, height: 330).opacity(0.6) }
            VStack(spacing: 6) {
                Text(tr("welcome.title")).font(.system(size: 24, weight: .semibold))
                Text(tr("welcome.text")).font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
            }
            EngineCard(model: model)
            SettingsGroup {
                SettingsRow("general.login") { LoginToggle() }
                SettingsRow("updates.auto", caption: "welcome.updates") { Toggle("", isOn: $settings.value.updates.checks).toggleStyle(PrismToggleStyle()) }
            }
            Label(tr("welcome.privacy"), systemImage: "hand.raised").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Button(tr("welcome.start")) { settings.value.general.hasFinishedOnboarding = true; model.sheet = nil }.buttonStyle(BrandButtonStyle()).keyboardShortcut(.defaultAction)
        }
        .padding(30).frame(width: 540)
    }
}
