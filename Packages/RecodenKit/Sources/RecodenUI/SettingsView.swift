import AppKit
import RecodenCore
import RecodenEngine
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    static let size = CGSize(width: 1000, height: 680)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Group {
                if !model.settingsSearch.trimmingCharacters(in: .whitespaces).isEmpty { SearchResults(model: model) }
                else if model.settingsPage == .presets { PresetsPage(model: model) }
                else if model.settingsPage == .groups { GroupsPage(model: model) }
                else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(model.settingsPage.title).font(.system(size: 20, weight: .semibold))
                            page
                        }
                        .padding(.horizontal, 32).padding(.top, 22).padding(.bottom, 32).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
                    }
                    .id(model.settingsPage)
                }
            }
            .padding(.top, 28).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.background)
        .ignoresSafeArea(edges: .top)
        .environment(\.reducesTransparency, model.settings.value.general.reducesTransparency)
        .environment(\.highlightedRow, model.highlighted)
        .prismatic()
    }

    @ViewBuilder private var page: some View {
        switch model.settingsPage {
        case .general: GeneralPage(model: model)
        case .appleMedia: AppleMediaPage(model: model)
        case .history: HistoryPage(model: model)
        case .workshop: WorkshopPage(model: model)
        case .engines: EnginesPage(model: model)
        case .privacy: PrivacyPage()
        case .advanced: AdvancedPage(model: model)
        case .updates: UpdatesPage(model: model)
        case .debug: DebugPage(model: model)
        case .donation: DonationPage()
        case .about: AboutPage()
        case .presets, .groups: EmptyView()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                TextField(tr("settings.search"), text: $model.settingsSearch).textFieldStyle(.plain).font(.system(size: 13))
                if !model.settingsSearch.isEmpty { IconButton(title: tr("common.clear"), symbol: "xmark.circle.fill", size: 18) { model.settingsSearch = "" } }
            }
            .padding(.horizontal, 9).frame(height: 30).background(Theme.raised.opacity(0.8), in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .padding(.horizontal, 12).padding(.top, 48).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(SettingsPage.sections, id: \.0) { section, pages in
                        Text(tr(section)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary).padding(.leading, 10).padding(.top, 10).padding(.bottom, 3)
                        ForEach(pages) { item($0) }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .frame(width: 208).glass()
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 0.5) }
    }

    private func item(_ page: SettingsPage) -> some View {
        let isSelected = page == model.settingsPage && model.settingsSearch.isEmpty
        return Button { model.settingsSearch = ""; model.highlighted = nil; model.settingsPage = page } label: {
            HStack(spacing: 9) {
                Image(systemName: page.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(page.color).frame(width: 24, height: 24).background(page.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(page.title).font(.system(size: 13, weight: isSelected ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 32)
            .background(isSelected ? Theme.brand.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What the search knows: the title key of every row, by page.
enum SettingsIndex {
    static let rows: [(SettingsPage, [String])] = [
        (.general, ["general.display", "general.theme", "general.language", "general.transparency", "general.login", "general.menuBar", "general.dvd", "finished.sound", "finished.quit", "finished.sleep", "finished.bounce", "finished.clear", "finished.notify", "general.cpu", "general.hardware", "general.awake", "output.where", "output.presetName", "subtitles.files", "subtitles.language", "subtitles.encoding", "subtitles.default"]),
        (.appleMedia, ["apple.add", "apple.playlist", "apple.remove", "apple.kind", "apple.genre"]),
        (.history, ["history.items", "history.days", "history.clear"]),
        (.presets, ["presets.add", "presets.import", "presets.export", "presets.devices"]),
        (.workshop, WorkshopTool.allCases.map { "tool.\($0.rawValue)" }),
        (.groups, ["groups.add"]),
        (.engines, ["engine.title", "engine.path", "engine.probePath", "engine.managed", "engine.brew"]),
        (.privacy, ["privacy.title"]),
        (.advanced, ["advanced.recursive", "advanced.subfolders", "advanced.trashOriginal", "advanced.trashSubtitles", "advanced.startWorkshop", "advanced.startExternal", "advanced.thumbnails", "advanced.creationDate", "advanced.modificationDate", "advanced.cover"]),
        (.updates, ["updates.auto", "updates.download", "updates.check"]),
        (.debug, ["debug.choose"]),
        (.donation, ["donate.title"]),
        (.about, ["about.license", "about.repository"]),
    ]

    @MainActor static func find(_ text: String) -> [(SettingsPage, String)] {
        let words = text.lowercased().split(separator: " ")
        return rows.flatMap { page, keys in
            let place = L10n.shared.everyLanguage("settings.\(page.rawValue)").lowercased()
            return keys.filter { key in let own = L10n.shared.everyLanguage(key).lowercased() + " " + (key.hasPrefix("subtitles.") ? L10n.shared.everyLanguage("group.subtitles").lowercased() + " " : "") + place; return words.allSatisfy { own.contains($0) } }.map { (page, $0) }
        }
    }
}

private struct SearchResults: View {
    @Bindable var model: AppModel
    var body: some View {
        let found = SettingsIndex.find(model.settingsSearch)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("settings.results")).font(.system(size: 20, weight: .semibold))
                if found.isEmpty { Text(tr("settings.noResults")).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                VStack(spacing: 6) {
                    ForEach(found, id: \.1) { page, key in
                        Button { model.settingsSearch = ""; model.settingsPage = page; model.highlighted = key } label: {
                            HStack(spacing: 12) {
                                Image(systemName: page.symbol).foregroundStyle(page.color).frame(width: 22)
                                Text(tr(key)).font(.system(size: 13))
                                Spacer()
                                Text(page.title).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
                            }
                            .padding(.horizontal, 14).frame(height: 40).card().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 32).padding(.top, 22).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension EnvironmentValues { @Entry var highlightedRow: String? }

struct SettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary).padding(.leading, 4) }
            // Every row draws a line above itself; the first one is cut off.
            VStack(spacing: 0) { content }.padding(.top, -0.5).clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .card()
        }
    }
}

/// A row named by its string key, which is also how a search finds and marks it.
struct SettingsRow<Control: View>: View {
    let key: String
    var title: String?
    var caption: String?
    var isWarning = false
    let control: Control
    @Environment(\.highlightedRow) private var highlighted
    @State private var glows = false

    init(_ key: String, title: String? = nil, caption: String? = nil, isWarning: Bool = false, @ViewBuilder control: () -> Control) { self.key = key; self.title = title; self.caption = caption; self.isWarning = isWarning; self.control = control() }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? tr(key)).font(.system(size: 13))
                if let caption { Text(tr(caption)).font(.system(size: 11)).foregroundStyle(isWarning ? Theme.amberInk : Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control.accessibilityLabel(title ?? tr(key))
        }
        .padding(.horizontal, 16).padding(.vertical, 9).frame(minHeight: 46)
        .background(Theme.brand.opacity(glows ? 0.16 : 0))
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5).padding(.leading, 16) }
        .onAppear { if highlighted == key { withAnimation(.easeIn(duration: 0.3).delay(0.15)) { glows = true }; withAnimation(.easeOut(duration: 0.8).delay(1.6)) { glows = false } } }
    }
}

struct SwitchRow: View {
    let key: String
    var caption: String?
    var isWarning = false
    @Binding var isOn: Bool
    init(_ key: String, caption: String? = nil, isWarning: Bool = false, isOn: Binding<Bool>) { self.key = key; self.caption = caption; self.isWarning = isWarning; _isOn = isOn }
    var body: some View { SettingsRow(key, caption: caption, isWarning: isWarning) { Toggle("", isOn: $isOn).toggleStyle(PrismToggleStyle()).fixedSize() } }
}

struct LoginToggle: View {
    @State private var isOn = SystemActions.opensAtLogin
    @State private var needsApproval = SystemActions.loginNeedsApproval
    var body: some View {
        HStack(spacing: 10) {
            if needsApproval { Button(tr("general.login.approve")) { SystemActions.openLoginSettings() }.buttonStyle(QuietButtonStyle(color: Theme.amberInk, fill: Theme.amberWash)) }
            Toggle("", isOn: Binding(get: { isOn || needsApproval }, set: { on in try? SystemActions.setOpensAtLogin(on); refresh() })).toggleStyle(PrismToggleStyle()).fixedSize()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }
    private func refresh() { isOn = SystemActions.opensAtLogin; needsApproval = SystemActions.loginNeedsApproval }
}
