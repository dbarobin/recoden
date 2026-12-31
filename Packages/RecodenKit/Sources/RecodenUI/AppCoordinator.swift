import AppKit
import Observation
import QuickLookUI
import RecodenCore
import RecodenEngine
import SwiftUI
import UserNotifications

/// Owns the windows, the menu bar item, the Dock tile and everything macOS sends to the app.
@MainActor
public final class AppCoordinator: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var model: AppModel!
    private var mainWindow: MainWindow?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private let notifications = Notifications()
    /// Files that arrive before the app is ready.
    private var early: [ExternalRequest] = []
    private var isReady = false
    private var isTerminating = false
    private var isSignalled = false
    private var signals: [any DispatchSourceSignal] = []
    private var previewed: [URL] = []

    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openAddress(_:reply:)), forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > index + 1 {
            let rest = CommandLine.arguments[(index + 2)...]
            Task { await Snapshots.write(to: URL(filePath: CommandLine.arguments[index + 1]), only: rest.first.flatMap { $0 == "all" ? nil : $0 }, variant: rest.dropFirst().first); exit(0) }
            return
        }
        #endif
        let settings = SettingsStore(), support = SupportFolder()
        try? support.create()
        L10n.shared.use(settings.value.general.language)
        // Without its history Recoden still converts.
        let center = ConversionCenter(settings: settings, support: support, history: try? HistoryStore(url: support.history))
        let model = AppModel(settings: settings, center: center, support: support)
        self.model = model
        model.openMain = { [weak self] in self?.showMain() }
        model.openSettings = { [weak self] in self?.showSettings($0) }
        model.openHistory = { [weak self] in self?.showHistory() }
        model.preview = { [weak self] in self?.preview($0) }
        model.applyAppearance()
        NSApp.mainMenu = MainMenu.make(self)
        NSApp.servicesProvider = self
        center.onEvent = { [weak self] in self?.handle($0) }
        notifications.onOpen = { [weak self] in self?.showMain() }
        settings.onChange { [weak self] old, new in self?.settingsChanged(old, new) }
        // By default an open sheet stops the app from quitting and the Mac from shutting down.
        NotificationCenter.default.addObserver(self, selector: #selector(sheetOpens(_:)), name: NSWindow.willBeginSheetNotification, object: nil)
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handleKey(event) == true ? nil : event }
        watchSignals()
        followProgress()
        applyMenuBar()
        showMain()
        if !settings.value.general.hasFinishedOnboarding { model.sheet = .onboarding }
        Task {
            await center.start()
            isReady = true
            early.forEach(model.handle)
            early = []
            model.checkForUpdatesIfDue()
        }
    }

    // MARK: Quitting

    @objc private func sheetOpens(_ notification: Notification) {
        let window = notification.object as? NSWindow
        // The sheet is attached right after this notification.
        DispatchQueue.main.async { window?.sheets.forEach { $0.preventsApplicationTerminationWhenModal = false } }
    }

    /// `kill` and a shutdown from a terminal clean up as Quit does.
    private func watchSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.isSignalled = true; NSApp.quitSoon() } }
            source.resume()
            signals.append(source)
        }
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, !isTerminating else { return .terminateNow }
        // The user may have pressed ⌘Q by mistake. A shutdown must not be held up by the question.
        let isShutdown = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        if !model.center.running.isEmpty, !isSignalled, !isShutdown, !model.settings.value.finished.quits || model.center.isWorking {
            let alert = NSAlert()
            alert.messageText = tr("quit.title", model.center.running.count)
            alert.informativeText = tr("quit.text")
            alert.addButton(withTitle: tr("quit.stay"))
            alert.addButton(withTitle: tr("quit.quit"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        isTerminating = true
        model.sheet = nil
        NSApp.windows.forEach { $0.orderOut(nil) }
        // FFmpeg gets a few seconds to close its files, and unfinished ones are removed.
        Task { await model.center.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { if model != nil { showMain() }; return false }

    // MARK: Files from outside

    @objc private func openAddress(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        if let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: text), let request = ExternalRequest(url) { receive(request) }
    }
    /// Files dropped on the Dock icon or opened with Recoden wait for Start, like those dropped on the window.
    public func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { receive(ExternalRequest(files: files, starts: false)) }
        urls.compactMap(ExternalRequest.init(_:)).forEach(receive)
    }
    /// "Convert with Recoden" in Finder's Quick Actions and Services.
    @objc func convertFiles(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { receive(ExternalRequest(files: files)) }
    }
    private func receive(_ request: ExternalRequest) { if isReady { model.handle(request) } else { early.append(request) } }

    // MARK: Windows

    private func showMain() {
        if mainWindow == nil {
            let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
            window.title = "Recoden"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            // An empty toolbar gives the title bar the height of the preset button.
            window.toolbar = NSToolbar(identifier: "Main")
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 680, height: 460)
            window.previewItems = { [weak self] in self?.previewed ?? [] }
            window.contentView = NSHostingView(rootView: MainView(model: model))
            window.center()
            window.setFrameAutosaveName("Main")
            mainWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    private func panel(_ size: CGSize, _ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: size.width * 0.86, height: 480)
        window.contentView = NSHostingView(rootView: view)
        window.center()
        return window
    }

    private func showSettings(_ page: SettingsPage) {
        model.settingsPage = page
        if settingsWindow == nil { settingsWindow = panel(SettingsView.size, SettingsView(model: model)) }
        settingsWindow?.title = tr("main.settings")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showHistory() {
        if historyWindow == nil { historyWindow = panel(CGSize(width: 760, height: 560), HistoryWindow(model: model)) }
        historyWindow?.title = tr("settings.history")
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Events

    private func settingsChanged(_ old: RecodenCore.Settings, _ new: RecodenCore.Settings) {
        if old.general.language != new.general.language {
            L10n.shared.use(new.general.language)
            NSApp.mainMenu = MainMenu.make(self)
            settingsWindow?.title = tr("main.settings")
            historyWindow?.title = tr("settings.history")
            if let item = statusItem { item.menu = statusMenu() }
        }
        if old.general.appearance != new.general.appearance { model.applyAppearance() }
        if old.general.showsMenuBar != new.general.showsMenuBar { applyMenuBar() }
    }

    private func handle(_ event: CenterEvent) {
        let finished = model.settings.value.finished
        switch event {
        case .failed(let job): if finished.notifies, !NSApp.isActive { notifications.send(tr("notify.failed"), job.source.lastPathComponent + "\n" + (job.issue.map(text) ?? "")) }
        case .appleMediaFailed: model.show(tr("toast.appleFailed"), symbol: "music.note", isWarning: true)
        case .allFinished(let completed, let failed):
            if finished.playsSound, completed > 0 { NSSound(named: "Glass")?.play() }
            if finished.bouncesDock { NSApp.requestUserAttention(.criticalRequest) }
            if finished.notifies, !NSApp.isActive { notifications.send(tr("notify.finished"), failed == 0 ? tr("notify.finished.text", completed) : tr("notify.finished.some", completed, failed)) }
            if finished.clearsList { withAnimation(Theme.spring) { model.center.clearCompleted() } }
            // Sleeping comes first; its countdown also takes care of quitting.
            if finished.sleeps { showMain(); model.sheet = .sleep } else if finished.quits, failed == 0 { NSApp.quitSoon() }
        }
    }

    // MARK: Menu bar

    private func applyMenuBar() {
        if model.settings.value.general.showsMenuBar, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.autosaveName = "Recoden"
            item.button?.image = Self.menuBarImage
            item.button?.setAccessibilityLabel("Recoden")
            item.menu = statusMenu()
            statusItem = item
        } else if !model.settings.value.general.showsMenuBar, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }
    private func statusMenu() -> NSMenu {
        let menu = NSMenu()
        for (key, action) in [("menu.main", #selector(openMain)), ("menu.add", #selector(addFiles)), ("", nil), ("main.start", #selector(startAll)), ("main.pause", #selector(pauseAll)), ("", nil), ("menu.settings", #selector(openSettings))] as [(String, Selector?)] {
            guard let action else { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: tr(key), action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(withTitle: tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }
    /// The mark of the app icon: two overlapping diamonds and a beam.
    static let menuBarImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            for x in [6.6, 11.4] {
                let path = NSBezierPath(roundedRect: NSRect(x: -3.5, y: -3.5, width: 7, height: 7), xRadius: 1.6, yRadius: 1.6)
                path.transform(using: AffineTransform(translationByX: x, byY: 9))
                var turn = AffineTransform(translationByX: x, byY: 9); turn.rotate(byDegrees: 45); turn.translate(x: -x, y: -9)
                path.transform(using: turn)
                path.lineWidth = 1.5
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    // MARK: Dock

    private func followProgress() {
        withObservationTracking {
            DockTile.update(count: model.center.jobs.count { $0.status == .running || $0.status == .waiting && $0.isReady }, fraction: model.center.overallFraction, isRunning: model.center.jobs.contains { $0.status.isActive })
        } onChange: { [weak self] in
            Task { @MainActor in
                // At most twice a second.
                try? await Task.sleep(for: .milliseconds(500))
                self?.followProgress()
            }
        }
    }

    // MARK: Keys and Quick Look

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === mainWindow, mainWindow?.attachedSheet == nil, !(mainWindow?.firstResponder is NSTextView), event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        switch event.keyCode {
        case 49 where !model.selection.isEmpty: preview(model.previewItems); return true
        case 51 where !model.selection.isEmpty, 117 where !model.selection.isEmpty: model.removeSelection(); return true
        case 53 where !model.selection.isEmpty: model.selection = []; return true
        default: return false
        }
    }

    private func preview(_ files: [URL]) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { return panel.orderOut(nil) }
        previewed = files.filter { FileManager.default.fileExists(atPath: $0.filePath) }
        guard !previewed.isEmpty else { return model.show(tr("toast.gone"), symbol: "questionmark.folder", isWarning: true) }
        mainWindow?.makeFirstResponder(mainWindow?.contentView)
        panel.makeKeyAndOrderFront(nil)
    }

    // MARK: Menu commands

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(startAll): model.center.jobs.contains { $0.status == .waiting || $0.status == .paused }
        case #selector(pauseAll): model.center.jobs.contains { $0.status == .running }
        case #selector(clearFinished): model.center.jobs.contains(where: \.status.isFinished)
        case #selector(selectAll): !model.center.jobs.isEmpty
        default: true
        }
    }
    @objc func addFiles() { showMain(); model.accept(Panels.files(folders: true)) }
    @objc func startAll() { model.center.startAll() }
    @objc func pauseAll() { model.center.pauseAll() }
    @objc func clearFinished() { withAnimation(Theme.spring) { model.center.clearFinished() } }
    @objc func selectAll() { if let editor = NSApp.keyWindow?.firstResponder as? NSText { editor.selectAll(nil) } else { model.selection = Set(model.center.jobs.map(\.id)) } }
    @objc func toggleWorkshop() { showMain(); withAnimation(Theme.spring) { model.showsWorkshop.toggle() } }
    @objc func showGrid() { model.settings.value.general.displayMode = .grid }
    @objc func showList() { model.settings.value.general.displayMode = .list }
    @objc func openHistoryWindow() { showHistory() }
    @objc func openSettings() { showSettings(model.settingsPage) }
    @objc func openAbout() { showSettings(.about) }
    @objc func openUpdates() { showSettings(.updates); model.checkForUpdates() }
    @objc func openMain() { showMain() }
    @objc func openGuide() { showMain(); model.sheet = .guide }
    @objc func openDonation() { showSettings(.donation) }
    @objc func openRepository() { NSWorkspace.shared.open(Links.repository) }
}

/// Answers for the Quick Look panel, which asks the key window.
final class MainWindow: NSWindow, QLPreviewPanelDataSource {
    var previewItems: () -> [URL] = { [] }
    private var shown: [URL] = []
    override nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { MainActor.assumeIsolated { shown = previewItems(); QLPreviewPanel.shared().dataSource = self } }
    override nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) { MainActor.assumeIsolated { QLPreviewPanel.shared().dataSource = nil } }
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { MainActor.assumeIsolated { shown.count } }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { MainActor.assumeIsolated { shown[index] as NSURL } }
}

/// A progress bar and a count on the Dock icon. The system's own badge would be red.
@MainActor
enum DockTile {
    private static var last: (Int, Int, Bool) = (0, 0, false)

    static func update(count: Int, fraction: Double, isRunning: Bool) {
        let state = (count, Int(fraction * 100), isRunning)
        guard state != last else { return }
        last = state
        let tile = NSApp.dockTile
        tile.contentView = isRunning ? NSHostingView(rootView: DockIcon(count: count, fraction: fraction)) : nil
        tile.display()
    }

    private struct DockIcon: View {
        let count: Int, fraction: Double
        var body: some View {
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .overlay(alignment: .bottom) { Capsule().fill(Color(hex: 0x0F1317)).frame(width: 94, height: 13).overlay(alignment: .leading) { Capsule().fill(Color(hex: 0x53BAC9)).frame(width: max(9, 90 * fraction), height: 9).padding(.leading, 2) }.padding(.bottom, 14) }
                .overlay(alignment: .topTrailing) { if count > 1 { Text(verbatim: "\(count)").font(.system(size: 21, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.onBrand).padding(.horizontal, 9).frame(minWidth: 34, minHeight: 34).background(Theme.brand, in: Capsule()) } }
                .frame(width: 128, height: 128)
        }
    }
}

@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: () -> Void = {}
    // Tests and tools have no bundle, and the center raises an exception without one.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    private var hasAsked = false

    override init() { super.init(); center?.delegate = self }

    func send(_ title: String, _ body: String) {
        guard let center else { return }
        Task {
            if !hasAsked { hasAsked = true; _ = try? await center.requestAuthorization(options: [.alert]) }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async { await MainActor.run { onOpen() } }
}

@MainActor
enum MainMenu {
    static func make(_ target: AppCoordinator) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem], isWindows: Bool = false) {
            let submenu = NSMenu(title: title), item = NSMenuItem()
            items.forEach(submenu.addItem)
            item.submenu = submenu
            menu.addItem(item)
            if isWindows { NSApp.windowsMenu = submenu }
        }
        func own(_ key: String, _ action: Selector, _ equivalent: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: tr(key), action: action, keyEquivalent: equivalent)
            item.target = target
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        func system(_ key: String, _ action: Selector, _ equivalent: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: tr(key), action: action, keyEquivalent: equivalent)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        add("Recoden", [own("menu.about", #selector(AppCoordinator.openAbout)), own("menu.updates", #selector(AppCoordinator.openUpdates)), .separator(), own("menu.settings", #selector(AppCoordinator.openSettings), ","), .separator(),
                        system("menu.hide", #selector(NSApplication.hide(_:)), "h"), system("menu.hideOthers", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(), system("menu.quit", #selector(NSApplication.terminate(_:)), "q")])
        add(tr("menu.file"), [own("menu.add", #selector(AppCoordinator.addFiles), "o"), .separator(), own("main.start", #selector(AppCoordinator.startAll), "\r"), own("main.pause", #selector(AppCoordinator.pauseAll), "."), own("menu.clearFinished", #selector(AppCoordinator.clearFinished), "k", [.command, .shift]), .separator(), system("menu.close", #selector(NSWindow.performClose(_:)), "w")])
        add(tr("menu.edit"), [system("menu.undo", Selector(("undo:")), "z"), system("menu.redo", Selector(("redo:")), "z", [.command, .shift]), .separator(), system("menu.cut", #selector(NSText.cut(_:)), "x"), system("menu.copy", #selector(NSText.copy(_:)), "c"), system("menu.paste", #selector(NSText.paste(_:)), "v"), own("menu.selectAll", #selector(AppCoordinator.selectAll), "a")])
        add(tr("menu.view"), [own("menu.grid", #selector(AppCoordinator.showGrid), "1"), own("menu.list", #selector(AppCoordinator.showList), "2"), .separator(), own("main.workshop", #selector(AppCoordinator.toggleWorkshop), "k"), own("main.history", #selector(AppCoordinator.openHistoryWindow), "y"), .separator(), system("menu.fullScreen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        add(tr("menu.window"), [system("menu.minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), system("menu.zoom", #selector(NSWindow.performZoom(_:))), .separator(), own("menu.main", #selector(AppCoordinator.openMain), "0")], isWindows: true)
        add(tr("menu.help"), [own("main.guide", #selector(AppCoordinator.openGuide), "?"), own("about.repository", #selector(AppCoordinator.openRepository)), own("donate.title", #selector(AppCoordinator.openDonation))])
        return menu
    }
}

extension NSApplication {
    /// Quits from the run loop. Waiting for FFmpeg inside a block of the main queue would hold up
    /// the very queue that reports its end, and the app would hang.
    func quitSoon() { perform(#selector(terminate(_:)), with: nil, afterDelay: 0, inModes: [.common]) }
}
