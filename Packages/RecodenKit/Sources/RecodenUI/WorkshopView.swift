import AppKit
import CoreImage
import RecodenCore
import RecodenEngine
import SwiftUI

struct WorkshopDrawer: View {
    @Bindable var model: AppModel
    private var tools: [WorkshopTool] { WorkshopTool.allCases.filter { !model.settings.value.workshop.disabled.contains($0) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(tr("main.workshop")).font(.system(size: 14, weight: .semibold)); Spacer(); IconButton(title: tr("common.close"), symbol: "xmark", size: 24) { withAnimation(Theme.spring) { model.showsWorkshop = false } } }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            ScrollView { VStack(spacing: 6) { ForEach(tools) { tool in Row(tool: tool) { model.sheet = .tool(tool, model.selectedFiles(for: tool)) } } }.padding(.horizontal, 12).padding(.bottom, 14) }
        }
        .frame(width: 300).glass()
        .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 0.5) }
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
    }

    private struct Row: View {
        let tool: WorkshopTool
        let action: () -> Void
        @State private var isHovering = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 12) {
                    Badge(symbol: tool.symbol, color: tool.color, size: 34).scaleEffect(isHovering ? 1.06 : 1)
                    VStack(alignment: .leading, spacing: 2) { Text(tool.title).font(.system(size: 13, weight: .medium)).lineLimit(1); Text(tool.summary).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.leading) }
                    Spacer(minLength: 0)
                }
                .padding(10).background(Theme.surface.opacity(isHovering ? 1 : 0.6), in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous).strokeBorder(isHovering ? tool.color.opacity(0.5) : Theme.border, lineWidth: 0.5)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering in withAnimation(Theme.spring) { isHovering = hovering } }
        }
    }
}

extension AppModel {
    /// Selected files a tool can take, so that it opens with them.
    func selectedFiles(for tool: WorkshopTool) -> [URL] {
        var seen = Set<URL>()
        return center.jobs.filter { selection.contains($0.id) && tool.fileExtensions.contains($0.source.pathExtension.lowercased()) && seen.insert($0.source).inserted }.map(\.source)
    }
}

struct ToolSheet: View {
    @Bindable var model: AppModel
    let tool: WorkshopTool
    @State var files: [URL]
    @State private var isTargeted = false
    @State private var pdf = PDFFilterOptions()
    @State private var audio = AudioToVideoOptions()
    @State private var color = ColorReplaceOptions()
    @State private var cutter = CutterOptions()
    @State private var hls = HLSOptions()
    @State private var camera = IPCameraOptions()
    @State private var metadata = MetadataOptions()
    @State private var presets: [String] = []

    private var isSingle: Bool { tool == .metadata || tool == .fileCutter }
    private var canStart: Bool {
        guard !files.isEmpty else { return false }
        return switch tool { case .multiPreset: !presets.isEmpty; case .hls: !hls.heights.isEmpty; default: true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: tool.title, subtitle: tool.summary, symbol: tool.symbol, color: tool.color)
            dropZone
            ScrollView { VStack(alignment: .leading, spacing: 14) { options }.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 400).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(tr(tool == .metadata && metadata.replacesOriginal ? "tool.replaces" : "tool.keeps")).font(.system(size: 11)).foregroundStyle(tool == .metadata && metadata.replacesOriginal ? Theme.amberInk : Theme.secondary)
                Spacer()
                Button(tr("common.cancel")) { model.sheet = nil }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                Button(tr(model.settings.value.advanced.startsWorkshop ? "tool.start" : "tool.add"), action: submit).buttonStyle(BrandButtonStyle()).disabled(!canStart).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 560)
        .onAppear { pdf = model.settings.value.workshop.pdf; cutter = model.settings.value.workshop.cutter; camera = model.settings.value.workshop.ipCamera; if isSingle { files = Array(files.prefix(1)) } }
    }

    private var dropZone: some View {
        Button { take(Panels.files(extensions: tool.fileExtensions)) } label: {
            VStack(spacing: 6) {
                if files.isEmpty {
                    Image(systemName: "plus.circle").font(.system(size: 22, weight: .light)).foregroundStyle(tool.color)
                    Text(tr(isSingle ? "tool.drop.one" : "tool.drop")).font(.system(size: 13))
                    Text(tool.fileExtensions.sorted().prefix(8).map { $0.uppercased() }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                } else {
                    ForEach(files.prefix(4), id: \.self) { file in
                        HStack(spacing: 8) { Image(systemName: FileTypes.kind(of: file)?.symbol ?? "doc").foregroundStyle(tool.color); Text(file.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle); Spacer(); Text(Format.bytes(file.fileSize)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary) }
                    }
                    if files.count > 4 { Text(tr("tool.more", files.count - 4)).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
                }
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 74)
            .background(isTargeted ? tool.color.opacity(0.08) : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous).strokeBorder(isTargeted ? tool.color : Theme.border, style: StrokeStyle(lineWidth: 1, dash: files.isEmpty ? [7, 5] : [])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in take(urls); return true } isTargeted: { isTargeted = $0 }
    }

    private func take(_ urls: [URL]) {
        let fitting = urls.filter { tool.fileExtensions.contains($0.pathExtension.lowercased()) }
        guard !fitting.isEmpty else { return }
        files = isSingle ? [fitting[0]] : files + fitting.filter { !files.contains($0) }
    }

    @ViewBuilder private var options: some View {
        switch tool {
        case .pdfFilter: PDFOptionsView(options: $pdf)
        case .audioToVideo:
            SettingsGroup {
                SettingsRow("audioVideo.image", caption: audio.image == nil ? "audioVideo.image.hint" : nil) { FilePick(file: $audio.image, extensions: FileTypes.image) }
                SettingsRow("editor.container") { Segments(values: [Container.mp4, .mkv], selection: $audio.container) { $0.title } }
                SettingsRow("editor.size") { Choice(label: tr("editor.size"), values: [PixelSize(1920, 1080), PixelSize(1280, 720), PixelSize(1080, 1080), PixelSize(1080, 1920)], selection: $audio.size) { $0.title } }
                SwitchRow("audioVideo.wave", isOn: $audio.showsWaveform)
            }
        case .colorReplace: ColorReplaceView(model: model, options: $color, file: files.first)
        case .fileCutter: CutterView(model: model, options: $cutter, file: files.first)
        case .hls:
            SettingsGroup {
                SettingsRow("hls.sizes", caption: "hls.sizes.hint") { HStack(spacing: 6) { ForEach(HLSOptions.ladder, id: \.self) { height in Tag(text: "\(height)p", isOn: hls.heights.contains(height)) { hls.heights.formSymmetricDifference([height]) } } } }
                SettingsRow("hls.segment") { Choice(label: tr("hls.segment"), values: [2, 4, 6, 10], selection: $hls.segmentSeconds) { tr("hls.seconds", $0) } }
            }
        case .ipCamera: FrameRateView(fps: $camera.fps)
        case .webOptimize: Label(tr("web.explain"), systemImage: "bolt.horizontal").font(.system(size: 12)).foregroundStyle(Theme.secondary)
        case .metadata: MetadataView(model: model, options: $metadata, file: files.first)
        case .multiPreset: PresetChecklist(model: model, selection: $presets)
        }
    }

    private struct Tag: View {
        let text: String, isOn: Bool
        let action: () -> Void
        var body: some View { Button(action: action) { Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit().fixedSize().foregroundStyle(isOn ? Theme.onBrand : Theme.secondary).padding(.horizontal, 9).frame(height: 24).background(isOn ? Theme.brand : Theme.raised, in: Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : []) }
    }

    private func submit() {
        let files = files
        model.sheet = nil
        switch tool {
        case .pdfFilter: model.addTool(files, .pdfFilter(pdf))
        case .audioToVideo: model.addTool(files, .audioToVideo(audio))
        case .colorReplace: model.addTool(files, .colorReplace(color))
        case .fileCutter: model.addTool(files, .fileCutter(cutter))
        case .hls: model.addTool(files, .hls(hls))
        case .ipCamera: model.addTool(files, .ipCamera(camera))
        case .webOptimize: model.addTool(files, .webOptimize)
        case .metadata: model.addTool(files, .metadata(metadata))
        case .multiPreset: model.addMulti(files, presets.compactMap { model.library.preset($0) })
        }
    }
}

struct FilePick: View {
    @Binding var file: URL?
    let extensions: Set<String>
    var body: some View {
        HStack(spacing: 6) {
            if let file { Text(file.lastPathComponent).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170); IconButton(title: tr("common.clear"), symbol: "xmark.circle", size: 22) { self.file = nil } }
            Button(tr("common.choose")) { if let url = Panels.file(extensions: extensions) { file = url } }.buttonStyle(QuietButtonStyle())
        }
    }
}

struct PDFOptionsView: View {
    @Binding var options: PDFFilterOptions
    var body: some View {
        SettingsGroup {
            SettingsRow("pdf.filter") { Choice(label: tr("pdf.filter"), values: PDFFilterOptions.Filter.allCases, selection: $options.filter) { tr("pdf.filter.\($0.rawValue)") } }
            if options.filter != .compress { SwitchRow("pdf.compressToo", isOn: $options.compressesToo) }
            if options.filter == .compress || options.compressesToo {
                SettingsRow("pdf.dpi", caption: "pdf.dpi.hint") { Segments(values: [72, 100, 150, 220, 300], selection: $options.dpi) { "\($0)" } }
                SettingsRow("editor.quality") { QualitySlider(value: $options.quality, range: 10...100) }
            }
        }
    }
}

struct CutterModeView: View {
    @Binding var options: CutterOptions
    var body: some View {
        SettingsGroup {
            SettingsRow("cutter.mode", caption: "cutter.mode.\(options.mode.rawValue)") { Segments(values: CutterOptions.Mode.allCases, selection: $options.mode) { tr("cutter.\($0.rawValue)") } }
            SwitchRow("cutter.numbers", isOn: $options.numbersFiles)
        }
    }
}

private struct CutterView: View {
    let model: AppModel
    @Binding var options: CutterOptions
    let file: URL?
    @State private var segments: [Segment] = []
    @State private var failed = false

    var body: some View {
        SettingsGroup { SettingsRow("cutter.list", caption: options.list == nil ? "cutter.list.hint" : nil) { FilePick(file: $options.list, extensions: ["cue", "edl", "json", "txt"]) } }
        CutterModeView(options: $options)
        if failed { Notice(text: tr(options.list == nil ? "issue.noChapters" : "issue.badSegments")) }
        if !segments.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(tr("cutter.pieces", segments.count)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                ForEach(Array(segments.prefix(30).enumerated()), id: \.offset) { index, segment in
                    HStack { Text(verbatim: "\(index + 1)").monospacedDigit().foregroundStyle(Theme.secondary).frame(width: 24, alignment: .trailing); Text(segment.title ?? "–").lineLimit(1); Spacer(); Text(Format.clock(segment.start) + " – " + (segment.end.map(Format.clock) ?? tr("cutter.end"))).monospacedDigit().foregroundStyle(Theme.secondary) }.font(.system(size: 12))
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        }
        Color.clear.frame(height: 0).task(id: [file, options.list]) { await read() }
    }

    private func read() async {
        failed = false
        segments = []
        guard let file else { return }
        let media = try? await model.center.engine?.probe(file)
        if let list = options.list { segments = (try? SegmentList.load(list, encoding: model.settings.value.subtitles.encoding, fps: media?.video?.fps ?? 25).segments) ?? [] } else { segments = SegmentList.chapters(media?.chapters ?? []) }
        failed = segments.isEmpty
    }
}

struct FrameRateView: View {
    @Binding var fps: Double?
    var body: some View {
        SettingsGroup { SettingsRow("camera.fps", caption: "camera.fps.hint") { Choice(label: tr("camera.fps"), values: [nil, 10, 12, 15, 20, 24, 25, 29.97, 30, 50, 60], selection: $fps) { $0.map { "\(Format.fps($0)) fps" } ?? tr("camera.auto") } } }
    }
}

private struct ColorReplaceView: View {
    let model: AppModel
    @Binding var options: ColorReplaceOptions
    let file: URL?
    @State private var original: CGImage?
    @State private var changed: CGImage?

    var body: some View {
        if let original {
            HStack(spacing: 10) {
                Image(decorative: original, scale: 1).resizable().aspectRatio(contentMode: .fit)
                Image(systemName: "arrow.right").foregroundStyle(Theme.secondary)
                Image(decorative: changed ?? original, scale: 1).resizable().aspectRatio(contentMode: .fit)
            }
            .frame(maxHeight: 150).clipShape(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)).frame(maxWidth: .infinity)
        }
        SettingsGroup {
            SettingsRow("color.from", caption: "color.from.hint") {
                HStack(spacing: 8) {
                    swatch($options.from)
                    IconButton(title: tr("color.pick"), symbol: "eyedropper") { NSColorSampler().show { color in let hex = color.map { Color(nsColor: $0).hex }; Task { @MainActor in if let hex { options.from = hex } } } }
                }
            }
            SettingsRow("color.to") { swatch($options.to) }
            SettingsRow("color.tolerance") { percent($options.tolerance, "color.tolerance") }
            SettingsRow("color.smoothness") { percent($options.smoothness, "color.smoothness") }
        }
        Color.clear.frame(height: 0)
            .task(id: file) { original = nil; changed = nil; if let file, let kind = FileTypes.kind(of: file) { original = await Thumbnails.make(file, kind: kind, engine: model.center.engine, size: 480) } }
            .task(id: Key(options: options, hasPicture: original != nil)) {
                // Waits until the slider rests.
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let original else { return }
                changed = Self.preview(original, options)
            }
    }
    private struct Key: Hashable { let options: ColorReplaceOptions, hasPicture: Bool }
    private static let context = CIContext()
    private static func preview(_ image: CGImage, _ options: ColorReplaceOptions) -> CGImage? {
        let table = ColorTable(options, size: 32), input = CIImage(cgImage: image)
        let output = input.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": table.size, "inputCubeData": table.data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
        return context.createCGImage(output, from: input.extent)
    }
    private func swatch(_ value: Binding<UInt32>) -> some View {
        HStack(spacing: 6) {
            Text(String(format: "#%06X", value.wrappedValue)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.secondary)
            ColorPicker("", selection: Binding(get: { Color(hex: value.wrappedValue) }, set: { value.wrappedValue = $0.hex }), supportsOpacity: false).labelsHidden()
        }
    }
    private func percent(_ value: Binding<Double>, _ key: String) -> some View {
        HStack(spacing: 10) { Slider(value: value, in: 0...60).tint(Theme.brand).frame(width: 170).accessibilityLabel(tr(key)); Text(verbatim: "\(Int(value.wrappedValue))%").font(.system(size: 13, weight: .medium)).monospacedDigit().frame(width: 38, alignment: .trailing) }
    }
}

private struct MetadataView: View {
    let model: AppModel
    @Binding var options: MetadataOptions
    let file: URL?
    @State private var cover: NSImage?
    @State private var hasCover = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous).fill(Theme.raised)
                    if let picture = options.cover.flatMap({ NSImage(contentsOf: $0) }) ?? (options.removesCover ? nil : cover) { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill).frame(width: 130, height: 130).clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)) } else { Image(systemName: "photo").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.secondary) }
                }
                .frame(width: 130, height: 130)
                .dropDestination(for: URL.self) { urls, _ in guard let url = urls.first(where: { FileTypes.kind(of: $0) == .image }) else { return false }; options.cover = url; options.removesCover = false; return true }
                HStack(spacing: 4) {
                    Button(tr("metadata.cover")) { if let url = Panels.file(extensions: FileTypes.image) { options.cover = url; options.removesCover = false } }.buttonStyle(QuietButtonStyle())
                    if options.cover != nil || hasCover && !options.removesCover { IconButton(title: tr("metadata.removeCover"), symbol: "xmark", size: 24, color: Theme.bronze) { options.cover = nil; options.removesCover = true } }
                }
            }
            VStack(spacing: 8) {
                ForEach(MetadataOptions.Field.allCases, id: \.self) { field in
                    HStack { Text(tr("metadata.\(field.rawValue)")).font(.system(size: 12)).foregroundStyle(Theme.secondary).frame(width: 62, alignment: .trailing); TextInput(title: tr("metadata.\(field.rawValue)"), text: Binding(get: { options.fields[field.rawValue] ?? "" }, set: { options.fields[field.rawValue] = $0 })) }
                }
            }
        }
        SettingsGroup { SwitchRow("metadata.replace", caption: "metadata.replace.hint", isWarning: true, isOn: $options.replacesOriginal) }
            .task(id: file) {
                guard let file, let media = try? await model.center.engine?.probe(file) else { return }
                options.fields = Dictionary(uniqueKeysWithValues: MetadataOptions.Field.allCases.map { ($0.rawValue, media.tags[$0.rawValue] ?? "") })
                hasCover = media.cover != nil
                cover = hasCover ? await Thumbnails.make(file, kind: .audio, engine: model.center.engine).map { NSImage(cgImage: $0, size: .zero) } : nil
            }
    }
}
