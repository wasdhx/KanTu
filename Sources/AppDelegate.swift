// Window lifecycle and menu dispatch adapted from SimpView's AppDelegate and
// WindowManager v2026-12-06.848bd89, (c) J.D. Purcell. See Vendor/SimpView/LICENSE.txt.
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "看图"

    let defaults: UserDefaults
    let sessions: SessionStateStore
    private(set) var directions: GestureDirections
    private lazy var settings = GestureSettingsPanel { [weak self] in self?.applyDirections($0) }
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
        settings.sync(directions)
        window.beginSheet(settings) { [weak self, weak window] _ in
            // AppKit can still report an attached sheet in this callback.
            DispatchQueue.main.async { [weak self, weak window] in
                self?.windows.first { $0.window === window }?.followCurrentPhoto()
            }
        }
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
        catch { NSLog("保存看图窗口失败 %@", error.localizedDescription) }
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
        if windows.isEmpty { newWindow() }
        else if !flag { active?.window.deminiaturize(nil) }
        return true
    }

    private func buildMenu() {
        let menu = NSMenu()
        NSApp.mainMenu = menu
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            menu.addItem(item)
            let result = NSMenu(title: title)
            item.submenu = result
            return result
        }
        let app = submenu(Self.displayName)
        app.addItem(withTitle: "关于" + Self.displayName, action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.command("设置…", ",") { [weak self] in self?.active?.showSettings() }
        app.addItem(.separator())
        app.addItem(withTitle: "退出" + Self.displayName, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("文件")
        file.command("新建窗口", "n") { [weak self] in self?.newWindow() }
        file.command("复制当前窗口", "n", shift: true) { [weak self] in self?.duplicateWindow() }
        file.addItem(.separator())
        file.command("打开图片…", "o") { [weak self] in self?.active?.openFile() }
        file.command("打开文件夹…", "o", shift: true) { [weak self] in self?.active?.openFolder() }
        file.addItem(.separator())
        file.command("收藏或取消收藏", "d") { [weak self] in self?.active?.toggleFavorite() }
        file.command("打开收藏夹", "d", shift: true) { [weak self] in self?.active?.showFavorites() }
        file.addItem(.separator())
        file.command("保存 PNG 副本…", "s", shift: true) { [weak self] in self?.active?.exportCopy() }
        file.command("关闭窗口", "w") { [weak self] in self?.active?.window.performClose(nil) }

        let view = submenu("显示")
        view.command("原始尺寸（100%）", "0") { [weak self] in self?.active?.actualSize() }
        view.command("适应窗口", "9") { [weak self] in self?.active?.fit() }
        view.command("放大", "=") { [weak self] in self?.active?.zoomIn() }
        view.command("缩小", "-") { [weak self] in self?.active?.zoomOut() }
        view.addItem(.separator())
        view.command("显示或隐藏缩略图", "t") { [weak self] in self?.active?.toggleSidebar() }
        view.command("沉浸看图", "i") { [weak self] in self?.active?.toggleImmersion() }
        view.command("照片信息", "i", shift:true) { [weak self] in self?.active?.toggleInfo() }
        let edit = submenu("编辑")
        edit.command("识别图片文字", "l") { [weak self] in self?.active?.toggleTextRecognition() }
        edit.command("向左旋转", "r") { [weak self] in self?.active?.rotateLeft() }
        edit.command("向右旋转", "r", shift:true) { [weak self] in self?.active?.rotateRight() }
        edit.command("裁切", "k") { [weak self] in self?.active?.startCrop() }
        edit.command("还原原图", "z") { [weak self] in self?.active?.resetEdits() }
        let windowsMenu = submenu("窗口")
        NSApp.windowsMenu = windowsMenu
        windowsMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowsMenu.addItem(withTitle: "将所有窗口移到前面", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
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
