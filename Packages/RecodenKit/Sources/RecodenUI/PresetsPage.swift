import AppKit
import RecodenCore
import RecodenEngine
import SwiftUI

struct PresetsPage: View {
    @Bindable var model: AppModel

    private var selected: Preset? { model.library.preset(model.selectedPreset) ?? model.library.presets.first }

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 270).overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 0.5) }
            if let selected { PresetEditor(model: model, preset: selected).id(selected.id) } else { Spacer() }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            Menu {
                ForEach(Preset.Kind.allCases, id: \.self) { kind in Button(tr("filter.\(kind.rawValue)")) { add(kind) } }
            } label: { Label(tr("presets.add"), systemImage: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.onBrand).frame(maxWidth: .infinity).frame(height: 30).background(Theme.brand, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)).contentShape(Rectangle()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).padding(14)
            ScrollView {
                LazyVStack(spacing: 2) { ForEach(model.library.presets) { row($0) } }.padding(.horizontal, 8)
            }
            HStack {
                Menu {
                    Button(tr("presets.import")) { importPresets() }
                    Button(tr("presets.export")) { export(model.library.presets.filter { !$0.isBuiltIn }) }.disabled(model.library.presets.allSatisfy(\.isBuiltIn))
                    if let selected { Button(tr("presets.exportOne")) { export([selected]) } }
                    Divider()
                    Button(tr("presets.devices")) { model.edit { library in for index in library.presets.indices where Preset.deviceIDs.contains(library.presets[index].id) { library.presets[index].isEnabled = true } } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 30, height: 28).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("presets.more"))
                Spacer()
                Text(tr("presets.count", model.library.presets.filter(\.isEnabled).count)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 12).frame(height: 40).overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
        }
    }

    private func row(_ preset: Preset) -> some View {
        let isSelected = preset.id == selected?.id
        return HStack(spacing: 9) {
            Toggle(isOn: Binding(get: { preset.isEnabled }, set: { on in update(preset.id) { $0.isEnabled = on } })) { EmptyView() }.toggleStyle(PrismCheckStyle()).accessibilityLabel(tr("presets.inMenu")).help(tr("presets.inMenu"))
            Button { model.selectedPreset = preset.id } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(name(of: preset)).font(.system(size: 13, weight: isSelected ? .medium : .regular)).lineLimit(1)
                        if !model.missing(preset).isEmpty { Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(Theme.amberInk).help(tr("preset.missing")) }
                    }
                    HStack(spacing: 4) {
                        Chip(text: tr("filter.\(preset.kind.rawValue)"), color: preset.kind.media.color)
                        if !preset.isBuiltIn { Chip(text: tr("presets.custom"), color: Theme.brand) }
                        if preset.kind == .video, let size = preset.video.size { Chip(text: size.title, color: Theme.secondary) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(isSelected ? Theme.brand.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
    }

    struct Chip: View {
        let text: String, color: Color
        var body: some View { Text(text).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(color).padding(.horizontal, 6).frame(height: 15).background(color.opacity(0.12), in: Capsule()) }
    }

    private func update(_ id: String, _ change: (inout Preset) -> Void) { model.edit { library in if let index = library.presets.firstIndex(where: { $0.id == id }) { change(&library.presets[index]) } } }

    private func add(_ kind: Preset.Kind) {
        var preset = Preset(name: tr("presets.new"), kind: kind)
        if kind == .audio { preset.container = .m4a }
        preset.audio.copiesCompatible = kind == .video
        model.edit { $0.presets.insert(preset, at: 0) }
        model.selectedPreset = preset.id
    }
    private func importPresets() {
        guard let url = Panels.file(extensions: ["json"]) else { return }
        do {
            let presets = try Library.imported(from: Data(contentsOf: url))
            model.edit { $0.presets.insert(contentsOf: presets, at: 0) }
            model.selectedPreset = presets.first?.id
        } catch { NSSound.beep(); model.importFailed = true }
    }
    private func export(_ presets: [Preset]) { if let data = try? Library.export(presets) { Panels.save(data, name: "Recoden Presets.json") } }
}

private struct PresetEditor: View {
    @Bindable var model: AppModel
    let preset: Preset
    @State private var renames = false
    @State private var newName = ""
    @State private var showsCommand = false

    private var bound: Binding<Preset> {
        Binding(get: { model.library.preset(preset.id) ?? preset }, set: { new in model.edit { library in if let index = library.presets.firstIndex(where: { $0.id == new.id }) { library.presets[index] = new.normalized } } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if model.importFailed { Notice(text: tr("presets.importFailed")) { Button(tr("common.done")) { model.importFailed = false }.buttonStyle(QuietButtonStyle()) } }
                if let missing = model.missing(preset).first { Notice(text: text(of: Issue(missing)) + " " + tr("preset.fix", missing.formula)) { Button(tr("engine.setUp")) { model.settingsPage = .engines }.buttonStyle(QuietButtonStyle()) } }
                switch preset.kind {
                case .video: video; audio
                case .audio: audio
                case .image: image
                }
                general
                if preset.kind != .image { command }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            if renames {
                HStack { TextInput(title: tr("presets.name"), text: $newName).onSubmit(rename); Button(tr("common.done"), action: rename).buttonStyle(BrandButtonStyle()) }
            } else { HStack(spacing: 12) { Badge(symbol: preset.kind.media.symbol, color: preset.kind.media.color, size: 36); Text(name(of: preset)).font(.system(size: 18, weight: .semibold)).lineLimit(2) } }
            FlowLayout(spacing: 8) {
                if preset.isBuiltIn { Button(tr("presets.reset")) { if var original = Preset.builtIn.first(where: { $0.id == preset.id }) { original.isEnabled = preset.isEnabled; bound.wrappedValue = original } }.buttonStyle(QuietButtonStyle()) }
                Button(tr("presets.duplicate")) { duplicate() }.buttonStyle(QuietButtonStyle())
                Button(tr("presets.rename")) { newName = name(of: preset); renames = true }.buttonStyle(QuietButtonStyle())
                if !preset.isBuiltIn { Button(tr("presets.delete")) { delete() }.buttonStyle(QuietButtonStyle(color: Theme.bronze, fill: Theme.bronzeWash)) }
            }
        }
    }

    // MARK: Forms

    private static let sizes: [PixelSize?] = [nil, PixelSize(3840, 2160), PixelSize(2560, 1440), PixelSize(1920, 1080), PixelSize(1280, 720), PixelSize(854, 480), PixelSize(720, 480), PixelSize(480, 480)]
    private static let rates: [Double?] = [nil, 10, 15, 24, 25, 30, 50, 60]

    private var video: some View {
        SettingsGroup(title: tr("editor.video")) {
            SettingsRow("editor.container") { Choice(label: tr("editor.container"), values: Container.allCases.filter { !$0.isAudioOnly }, selection: bound.container) { $0.title } }
            if preset.container != .gif, preset.container != .dvd {
                SettingsRow("editor.codec") { Choice(label: tr("editor.codec"), values: preset.container.videoCodecs + [.copy], selection: bound.video.codec) { codecTitle($0) } }
                if preset.video.codec.hardwareEncoder != nil { SwitchRow("editor.hardware", isOn: bound.video.allowsHardware) }
            }
            if preset.video.codec.usesQuality {
                SettingsRow("editor.rate") { Segments(values: VideoOptions.Rate.allCases, selection: bound.video.rate) { tr("rate.\($0.rawValue)") } }
                if preset.video.rate == .quality { SettingsRow("editor.quality") { QualitySlider(value: bound.video.quality) } }
            }
            if preset.video.codec.usesQuality && preset.video.rate == .bitRate || preset.container == .dvd {
                SettingsRow("editor.bitRate") { HStack(spacing: 6) { NumberField(title: tr("editor.bitRate"), value: bound.video.kilobits, range: 100...400_000, width: 84); Text(verbatim: "kbps").font(.system(size: 12)).foregroundStyle(Theme.secondary) } }
            }
            if preset.video.codec != .copy, preset.container != .dvd {
                SettingsRow("editor.size") { SizeField(size: bound.video.size, sizes: Self.sizes) }
                if preset.video.size != nil { SettingsRow("editor.scaling", caption: "editor.scaling.hint") { Segments(values: VideoOptions.Scaling.allCases, selection: bound.video.scaling) { tr("scaling.\($0.rawValue)") } } }
                SettingsRow("editor.fps") { Choice(label: tr("editor.fps"), values: Self.rates.contains(preset.video.fps) ? Self.rates : Self.rates + [preset.video.fps], selection: bound.video.fps) { $0.map { "\(Format.fps($0)) fps" } ?? tr("editor.original") } }
                if ![.h264, .gif, .mpeg2].contains(preset.video.codec) { SwitchRow("editor.toneMap", caption: "editor.toneMap.hint", isOn: bound.video.mapsHDRToSDR) }
            }
            if preset.container.subtitleCodec != nil {
                SettingsRow("editor.subtitles", caption: "editor.subtitles.\(preset.video.subtitles.rawValue)") { Choice(label: tr("editor.subtitles"), values: VideoOptions.Subtitles.allCases.filter { $0 != .burn || preset.video.codec != .copy }, selection: bound.video.subtitles) { tr("subtitles.mode.\($0.rawValue)") } }
            }
            if preset.container == .mp4 || preset.container == .mov { SwitchRow("editor.fastStart", caption: "editor.fastStart.hint", isOn: bound.video.fastStart) }
        }
    }

    @ViewBuilder private var audio: some View {
        if preset.container != .gif {
            SettingsGroup(title: tr("editor.audio")) {
                if preset.kind == .audio { SettingsRow("editor.container") { Choice(label: tr("editor.container"), values: Container.allCases.filter(\.isAudioOnly), selection: bound.container) { $0.title } } }
                if preset.container.audioCodecs.count > 1 { SettingsRow("editor.codec") { Choice(label: tr("editor.codec"), values: preset.container.audioCodecs, selection: bound.audio.codec) { $0 == .none ? tr("editor.noAudio") : $0.title } } }
                if preset.audio.codec != .none {
                    if !preset.audio.codec.isLossless {
                        SettingsRow("editor.quality") {
                            HStack(spacing: 8) {
                                Choice(label: tr("editor.quality"), values: [.low, .medium, .high, .custom], selection: bound.audio.quality) { tr("quality.\($0.rawValue)") }
                                if preset.audio.quality == .custom { NumberField(title: tr("editor.bitRate"), value: bound.audio.kilobits, range: 32...640) } else { Text(verbatim: "\(preset.audio.effectiveKilobits)").monospacedDigit() }
                                Text(verbatim: "kbps").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            .font(.system(size: 13))
                        }
                    } else { SettingsRow("editor.quality") { Text(tr("quality.lossless")).font(.system(size: 13)).foregroundStyle(Theme.secondary) } }
                    if preset.audio.codec != .opus { SettingsRow("editor.sampleRate") { Choice(label: tr("editor.sampleRate"), values: [nil, 22050, 44100, 48000, 96000], selection: bound.audio.sampleRate) { $0.map { String(format: "%.1f kHz", Double($0) / 1000) } ?? tr("editor.original") } } }
                    SettingsRow("editor.channels") { Choice(label: tr("editor.channels"), values: [nil, 1, 2, 6], selection: bound.audio.channels) { $0.map { tr("channels.\($0)") } ?? tr("editor.original") } }
                    if preset.maxDuration == nil { SwitchRow("editor.copyAudio", caption: "editor.copyAudio.hint", isOn: bound.audio.copiesCompatible) }
                }
            }
        }
    }

    private var image: some View {
        SettingsGroup(title: tr("editor.image")) {
            SettingsRow("editor.format") { Choice(label: tr("editor.format"), values: ImageFormat.allCases, selection: bound.image.format) { $0.title } }
            if preset.image.format.usesQuality { SettingsRow("editor.quality") { QualitySlider(value: bound.image.quality) } }
            SettingsRow("editor.maxSize", caption: "editor.maxSize.hint") { Choice(label: tr("editor.maxSize"), values: [nil, 512, 1024, 1600, 2048, 3840, 4096], selection: bound.image.maxDimension) { $0.map { "\($0) px" } ?? tr("editor.original") } }
            SwitchRow("editor.exif", isOn: bound.image.keepsMetadata)
            SwitchRow("editor.profile", isOn: bound.image.keepsColorProfile)
        }
    }

    @ViewBuilder private var general: some View {
        if preset.kind != .image {
            SettingsGroup { SwitchRow("editor.metadata", caption: "editor.metadata.hint", isOn: bound.keepsMetadata) }
        }
    }

    private var command: some View {
        DisclosureGroup(isExpanded: $showsCommand) {
            Text(commandText).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled).padding(14).frame(maxWidth: .infinity, alignment: .leading).card().padding(.top, 8)
        } label: { Text(tr("editor.command")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary) }
    }

    /// The arguments for an ordinary film, with the installed FFmpeg.
    private var commandText: String {
        var media = MediaInfo(), picture = MediaInfo.Stream(), sound = MediaInfo.Stream()
        picture.kind = .video; picture.codec = "h264"; picture.width = 1920; picture.height = 1080; picture.fps = 30
        sound.index = 1; sound.kind = .audio; sound.codec = "aac"; sound.channels = 2; sound.sampleRate = 48000
        media.streams = [picture, sound]; media.duration = 60
        guard let engine = model.center.engine else { return tr("engine.missing") }
        var context = EncodeContext(engine: engine.capabilities)
        context.prefersHardware = model.settings.value.performance.prefersHardware
        context.dvd = model.settings.value.general.dvdStandard
        do { return try CommandBuilder(context).plan(preset, media: media, source: URL(filePath: "/input.mp4"), output: URL(filePath: "/output." + preset.fileExtension)).steps.map { "ffmpeg " + $0.arguments.map(Job.quoted).joined(separator: " ") }.joined(separator: "\n\n") }
        catch { return (error as? Issue).map(text) ?? "" }
    }

    private func codecTitle(_ codec: VideoCodec) -> String {
        if codec == .copy { return tr("editor.copyVideo") }
        let hardware = codec.hardwareEncoder.map { model.center.engine?.capabilities.has($0) == true } ?? false
        return codec.title + (hardware ? " ⚡︎" : "")
    }

    // MARK: Actions

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { bound.wrappedValue.name = preset.isBuiltIn && name == tr("preset.\(preset.id)") ? "" : name }
        renames = false
    }
    private func duplicate() {
        var copy = preset
        copy.id = UUID().uuidString
        copy.name = name(of: preset) + " 2"
        copy.isEnabled = true
        model.edit { library in library.presets.insert(copy, at: (library.presets.firstIndex { $0.id == preset.id } ?? -1) + 1) }
        model.selectedPreset = copy.id
    }
    private func delete() {
        model.edit { library in
            library.presets.removeAll { $0.id == preset.id }
            for index in library.groups.indices { library.groups[index].presetIDs.removeAll { $0 == preset.id } }
        }
        model.selectedPreset = nil
    }
}

struct QualitySlider: View {
    @Binding var value: Int
    var range = 1...100
    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }), in: Double(range.lowerBound)...Double(range.upperBound)).tint(Theme.brand).frame(width: 170).accessibilityLabel(tr("editor.quality"))
            Text(verbatim: "\(value)").font(.system(size: 13, weight: .medium)).monospacedDigit().frame(width: 30, alignment: .trailing)
        }
    }
}

private struct SizeField: View {
    @Binding var size: PixelSize?
    let sizes: [PixelSize?]
    @State private var isCustom = false
    var body: some View {
        HStack(spacing: 6) {
            if isCustom, size != nil {
                NumberField(title: tr("editor.width"), value: Binding(get: { size?.width ?? 1920 }, set: { size?.width = $0 }), range: 16...8192)
                Text(verbatim: "×").foregroundStyle(Theme.secondary)
                NumberField(title: tr("editor.height"), value: Binding(get: { size?.height ?? 1080 }, set: { size?.height = $0 }), range: 16...8192)
            }
            Choice(label: tr("editor.size"), values: (sizes.contains(size) ? sizes : sizes + [size]).map(Option.size) + [.custom], selection: Binding(get: { isCustom ? .custom : .size(size) }, set: { choice in
                switch choice { case .custom: isCustom = true; if size == nil { size = PixelSize(1920, 1080) }; case .size(let new): isCustom = false; size = new }
            })) { choice in switch choice { case .custom: tr("editor.customSize"); case .size(let size): size?.title ?? tr("editor.original") } }
        }
    }
    private enum Option: Hashable { case size(PixelSize?), custom }
}

// MARK: Groups

struct GroupsPage: View {
    @Bindable var model: AppModel
    private var selected: CustomGroup? { model.library.groups.first { $0.id == model.selectedGroup } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.library.groups) { group in
                            Button { model.selectedGroup = group.id } label: {
                                HStack(spacing: 10) {
                                    Badge(symbol: "square.stack", color: Theme.brand, size: 28)
                                    VStack(alignment: .leading, spacing: 2) { Text(group.name).font(.system(size: 13)).lineLimit(1); Text(tr("groups.count", group.presetIDs.count)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondary) }
                                    Spacer(minLength: 0)
                                }
                                .padding(8).background(group.id == selected?.id ? Theme.brand.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8).padding(.top, 8)
                }
                HStack(spacing: 2) {
                    IconButton(title: tr("groups.add"), symbol: "plus") { let group = CustomGroup(name: tr("groups.new")); model.edit { $0.groups.append(group) }; model.selectedGroup = group.id }
                    IconButton(title: tr("groups.remove"), symbol: "minus", color: Theme.bronze) { model.edit { $0.groups.removeAll { $0.id == model.selectedGroup } }; model.selectedGroup = nil }.disabled(selected == nil).opacity(selected == nil ? 0.4 : 1)
                    Spacer()
                }
                .padding(.horizontal, 10).frame(height: 40).overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
            }
            .frame(width: 230).overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 0.5) }
            if let selected { editor(selected).id(selected.id) } else {
                VStack(spacing: 10) {
                    Image(systemName: "square.stack").font(.system(size: 34, weight: .light))
                    Text(tr("groups.none")).font(.system(size: 14))
                    Text(tr("groups.hint")).font(.system(size: 12)).multilineTextAlignment(.center).frame(maxWidth: 300)
                }
                .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func editor(_ group: CustomGroup) -> some View {
        let bound = Binding(get: { model.library.groups.first { $0.id == group.id } ?? group }, set: { new in model.edit { library in if let index = library.groups.firstIndex(where: { $0.id == new.id }) { library.groups[index] = new } } })
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsGroup {
                    SettingsRow("groups.name") { TextInput(title: tr("groups.name"), text: bound.name).frame(width: 220) }
                    SettingsRow("groups.folder", caption: group.folder.isEmpty ? "groups.folder.default" : nil) {
                        HStack(spacing: 8) {
                            if !group.folder.isEmpty { FolderField(path: group.folder) { bound.wrappedValue.folder = $0 }.frame(width: 200); IconButton(title: tr("common.clear"), symbol: "xmark.circle") { bound.wrappedValue.folder = "" } }
                            else { Button(tr("common.choose")) { if let folder = Panels.folder(startingAt: "~") { bound.wrappedValue.folder = folder } }.buttonStyle(QuietButtonStyle()) }
                        }
                    }
                    SettingsRow("groups.suffix", caption: "groups.suffix.hint") { TextInput(title: tr("groups.suffix"), text: bound.suffix, prompt: "-web").frame(width: 140) }
                    SettingsRow("groups.followUp") { Choice(label: tr("groups.followUp"), values: CustomGroup.FollowUp.allCases, selection: bound.followUp) { tr("followUp.\($0.rawValue)") } }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("groups.presets")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary).padding(.leading, 4)
                    PresetChecklist(model: model, selection: bound.presetIDs)
                }
            }
            .padding(24)
        }
    }
}

struct PresetChecklist: View {
    let model: AppModel
    @Binding var selection: [String]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
            ForEach(model.library.presets) { preset in
                let isOn = selection.contains(preset.id)
                Button { if isOn { selection.removeAll { $0 == preset.id } } else { selection.append(preset.id) } } label: {
                    HStack(spacing: 8) { CheckMark(isOn: isOn); Image(systemName: preset.kind.media.symbol).font(.system(size: 11)).foregroundStyle(preset.kind.media.color); Text(name(of: preset)).font(.system(size: 12)).lineLimit(1); Spacer(minLength: 0) }
                        .padding(.horizontal, 10).frame(height: 34).card(selected: isOn).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
