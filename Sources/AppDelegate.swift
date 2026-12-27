// Window lifecycle and menu dispatch adapted from SimpView's AppDelegate and
// WindowManager v2026-12-06.848bd89, (c) J.D. Purcell. See Vendor/SimpView/LICENSE.txt.
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let defaults: UserDefaults
    let sessions: SessionStateStore
    private(set) var directions: GestureDirections
    private(set) var language: AppLanguage
    private(set) var languagePicker: LanguagePicker?
    private lazy var settings = GestureSettingsPanel(
        onChange: { [weak self] in self?.applyDirections($0) },
        onLanguageChange: { [weak self] in self?.changeLanguage($0) }
    )
    private(set) var windows: [ViewerController] = []
    private(set) var favorites: [String]
    private(set) var positions: [String: String]
    private let favoriteKey = "favoriteImagePathsV1"
    private let positionsKey = "lastViewedImageByFolderV1"
    private var pendingLaunchURLs: [URL] = []
    private var firstPreview: ImagePreloadCache?
    private var didFinishLaunching = false
    private var terminating = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = AppLanguage.saved(in: defaults) ?? .simplifiedChinese
        sessions = SessionStateStore(defaults: defaults)
        directions = GestureDirections(defaults: defaults)
        favorites = defaults.stringArray(forKey: favoriteKey) ?? []
        positions = defaults.dictionary(forKey: positionsKey) as? [String: String] ?? [:]
        super.init()
    }

    var active: ViewerController? {
        windows.first { $0.window === NSApp.keyWindow } ?? windows.last
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if AppLanguage.saved(in: defaults) != nil {
            finishOpeningWindows()
            return
        }

        // Until the first choice, no menu or Dock action may open a viewer.
        let menu = NSMenu()
        let app = NSMenu(title: "看图 · KanTu")
        let item = NSMenuItem(title: app.title, action: nil, keyEquivalent: "")
        item.submenu = app
        menu.addItem(item)
        app.addItem(withTitle: "退出 / Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.addItem(withTitle: "关闭 / Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu
        let picker = LanguagePicker { [weak self] choice in
            guard let self, !self.didFinishLaunching else { return }
            self.language = choice
            choice.save(to: self.defaults)
            self.finishOpeningWindows()
            self.languagePicker?.close()
            self.languagePicker = nil
        }
        languagePicker = picker
        picker.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finishOpeningWindows() {
        buildMenu()
        didFinishLaunching = true
        // Explicit Finder opens take precedence over the previous session.
        if !pendingLaunchURLs.isEmpty {
            let urls = pendingLaunchURLs
            pendingLaunchURLs.removeAll()
            openExternal(urls)
        } else if case .loaded(let session) = sessions.load() {
            for state in session.windows where state.imagePath != nil {
                let controller = newWindow(restoring: state)
                if state.isMiniaturized { controller.window.miniaturize(nil) }
            }
        }
        if windows.isEmpty { newWindow() }
        if windows.allSatisfy({ $0.window.isMiniaturized }) { windows.last?.window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        openExternal(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    func openExternal(_ urls: [URL]) {
        let hdr = DisplayRange.supported && defaults.string(forKey: "viewerDisplayRange") != DisplayRange.standard.rawValue
        guard didFinishLaunching else {
            if pendingLaunchURLs.isEmpty, let first = urls.first {
                firstPreview = ImagePreloadCache.preparing(first, hdr: hdr)
            }
            pendingLaunchURLs.append(contentsOf: urls)
            languagePicker?.makeKeyAndOrderFront(nil)
            return
        }
        for url in urls {
            let empty = active.flatMap { $0.isEmpty ? $0 : nil }
            let early = firstPreview ?? (empty == nil ? ImagePreloadCache.preparing(url, hdr: hdr) : nil)
            firstPreview = nil
            let target = empty ?? newWindow()
            target.open(url, prepared: early)
            target.window.makeKeyAndOrderFront(nil)
        }
    }

    @discardableResult
    func newWindow(restoring state: SessionWindowState? = nil, duplicate: Bool = false) -> ViewerController {
        let previous = active?.window
        let controller = ViewerController(owner: self, state: state)
        let window = controller.window
        windows.append(controller)
        if let state, !duplicate {
            window.setFrame(sessions.restoredFrame(for: state.frame, window: window), display: false)
        } else if let previous {
            if duplicate { window.setFrame(previous.frame, display: false) }
            let top = NSPoint(x: previous.frame.minX + 26, y: previous.frame.maxY - 26)
            window.cascadeTopLeft(from: top)
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        if let state { controller.restoreSession(state) }
        return controller
    }

    func duplicateWindow() {
        guard let state = active?.captureSessionState() else { newWindow(); return }
        newWindow(restoring: state, duplicate: true)
    }

    func showSettings(in window: NSWindow) {
        if let parent = settings.sheetParent {
            parent.makeKeyAndOrderFront(nil)
            return
        }
        guard window.attachedSheet == nil else { return }
        active?.spaceTap.cancel()
        settings.sync(directions, language: language)
        window.beginSheet(settings) { [weak self, weak window] _ in
            // AppKit can still report an attached sheet in this callback.
            DispatchQueue.main.async { [weak self, weak window] in
                self?.windows.first { $0.window === window }?.followCurrentPhoto()
            }
        }
    }

    private func changeLanguage(_ choice: AppLanguage) {
        guard choice != language else { return }
        language = choice
        choice.save(to: defaults)
        settings.sync(directions, language: language)
        buildMenu()
        for viewer in windows { viewer.applyLanguage() }
    }

    func applyDirections(_ value: GestureDirections) {
        let followChanged = value.followPhoto != directions.followPhoto
        let reframe = followChanged || value.openAtNativeSize != directions.openAtNativeSize
        let resize = value.openAtNativeSize != directions.openAtNativeSize ||
            (value.openAtNativeSize && value.fillGaps != directions.fillGaps)
        directions = value
        value.save(to: defaults)
        if resize {
            for viewer in windows where !viewer.isLoading && viewer.cropView == nil && viewer.recognition == nil {
                if value.openAtNativeSize { viewer.imageView.actualSize(cover: value.fillGaps) } else { viewer.fit() }
            }
        }
        for controller in windows {
            controller.imageView.directions = value
            if followChanged { controller.sizing.beginPhoto() }
            if reframe { controller.followCurrentPhoto() }
        }
    }

    func remember(_ url: URL, in collection: String) {
        let path = url.standardizedFileURL.path
        guard positions[collection] != path else { return }
        positions[collection] = path
        defaults.set(positions, forKey: positionsKey)
    }

    func toggleFavorite(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let index = favorites.firstIndex(of: path) { favorites.remove(at: index) }
        else { favorites.append(path) }
        defaults.set(favorites, forKey: favoriteKey)
        for controller in windows { controller.favoritesDidChange() }
    }

    func saveSession() {
        // Save from back to front, so the key window gets focus when restored.
        let ordered = NSApp.orderedWindows.reversed().compactMap { window in
            windows.first { $0.window === window }
        }
        let hidden = windows.filter { item in !ordered.contains { $0 === item } }
        let snapshots = (hidden + ordered).compactMap { $0.captureSessionState() }
        let state = SessionState(formatVersion: SessionState.currentFormatVersion, windows: snapshots)
        do { try sessions.save(state) }
        catch { NSLog("Failed to save the KanTu session: %@", error.localizedDescription) }
    }

    func didClose(_ controller: ViewerController) {
        // Closing the last window also terminates this app. Keep its final image.
        if !terminating && windows.count == 1 { saveSession() }
        windows.removeAll { $0 === controller }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminating = true
        if !windows.isEmpty { saveSession() }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard didFinishLaunching else {
            languagePicker?.makeKeyAndOrderFront(nil)
            return true
        }
        if windows.isEmpty { newWindow() }
        else if !flag { active?.window.deminiaturize(nil) }
        return true
    }

    private func buildMenu() {
        let menu = NSMenu()
        NSApp.mainMenu = menu
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            menu.addItem(item)
            let result = NSMenu(title: title)
            item.submenu = result
            return result
        }
        let app = submenu(language.appName)
        app.command(language.about, "") { [weak self] in
            guard let self else { return }
            NSApp.orderFrontStandardAboutPanel(options: [.applicationName: self.language.appName])
        }
        app.addItem(.separator())
        app.command(language.settingsMenu, ",") { [weak self] in self?.active?.showSettings() }
        app.addItem(.separator())
        app.addItem(withTitle: language.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu(language.file)
        file.command(language.newWindow, "n") { [weak self] in self?.newWindow() }
        file.command(language.duplicateWindow, "n", shift: true) { [weak self] in self?.duplicateWindow() }
        file.addItem(.separator())
        file.command(language.openImage + "…", "o") { [weak self] in self?.active?.openFile() }
        file.command(language.openFolder + "…", "o", shift: true) { [weak self] in self?.active?.openFolder() }
        file.addItem(.separator())
        file.command(language.toggleFavorite, "d") { [weak self] in self?.active?.toggleFavorite() }
        file.command(language.openFavorites, "d", shift: true) { [weak self] in self?.active?.showFavorites() }
        file.addItem(.separator())
        file.command(language.savePNG, "s", shift: true) { [weak self] in self?.active?.exportCopy() }
        file.command(language.closeWindow, "w") { [weak self] in self?.active?.window.performClose(nil) }

        let view = submenu(language.view)
        view.command(language.actualSize, "0") { [weak self] in self?.active?.actualSize() }
        view.command(language.fit, "9") { [weak self] in self?.active?.fit() }
        view.command(language.zoomIn, "=") { [weak self] in self?.active?.zoomIn() }
        view.command(language.zoomOut, "-") { [weak self] in self?.active?.zoomOut() }
        view.addItem(.separator())
        view.command(language.toggleThumbnails, "t") { [weak self] in self?.active?.toggleSidebar() }
        view.command(language.immersive, "i") { [weak self] in self?.active?.toggleImmersion() }
        view.command(language.photoInfo, "i", shift:true) { [weak self] in self?.active?.toggleInfo() }
        let edit = submenu(language.edit)
        edit.command(language.recognize, "l") { [weak self] in self?.active?.toggleTextRecognition() }
        edit.command(language.rotateLeft, "r") { [weak self] in self?.active?.rotateLeft() }
        edit.command(language.rotateRight, "r", shift:true) { [weak self] in self?.active?.rotateRight() }
        edit.command(language.crop, "k") { [weak self] in self?.active?.startCrop() }
        edit.command(language.revert, "z") { [weak self] in self?.active?.resetEdits() }
        let windowsMenu = submenu(language.window)
        NSApp.windowsMenu = windowsMenu
        windowsMenu.addItem(withTitle: language.minimize, action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowsMenu.addItem(withTitle: language.bringAllToFront, action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
    }
}

private extension NSMenu {
    func command(_ title: String, _ key: String, shift: Bool = false, _ action: @escaping () -> Void) {
        let item = ViewerMenuItem(title: title, key: key, action: action)
        item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
        addItem(item)
    }
}

private final class ViewerMenuItem: NSMenuItem {
    private let performAction: () -> Void

    init(title: String, key: String, action: @escaping () -> Void) {
        performAction = action
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func invoke() { performAction() }
}
