import AppKit

@MainActor
func chooseLanguage(_ language: AppLanguage, in manager: AppDelegate) {
    let picker = manager.languagePicker!
    precondition(picker.isVisible && manager.windows.isEmpty)
    let stack = picker.contentView!.subviews.compactMap { $0 as? NSStackView }.first!
    let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
    precondition(buttons.map(\.title) == ["简体中文", "English"])
    buttons.first { $0.title == language.name }!.performClick(nil)
    precondition(manager.languagePicker == nil && !picker.isVisible && manager.language == language)
}

@MainActor
func switchLanguage(_ language: AppLanguage, in settings: GestureSettingsPanel) {
    let control = settings.languagePicker
    control.selectedSegment = AppLanguage.allCases.firstIndex(of: language)!
    precondition(control.sendAction(control.action!, to: control.target))
    settings.contentView!.layoutSubtreeIfNeeded()
}

@MainActor
func testLanguageChoice(in folder: URL) throws {
    let suite = "test.viewer.language." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        defaults.removePersistentDomain(forName: suite)
        NSApp.delegate = nil
    }
    let launch = Notification(name: NSApplication.didFinishLaunchingNotification)
    let first = folder.appendingPathComponent("1.tiff")
    let second = folder.appendingPathComponent("2.tiff")
    // Upgrade an existing profile. Explicit opens before and during the
    // picker must take precedence over previously saved windows.
    let prior = AppDelegate(defaults: defaults)
    prior.toggleFavorite(first)
    prior.remember(second, in: folder.path)
    var directions = GestureDirections()
    directions.reverseVerticalPan = true
    directions.followPhoto = false
    directions.save(to: defaults)
    let snapshot = SessionWindowState(
        frame: SessionRect(x: 200, y: 200, width: 640, height: 460),
        imagePath: second.path, viewport: nil, isMiniaturized: false,
        favoritesMode: false, sidebarVisible: false, range: .standard)
    try prior.sessions.save(SessionState(formatVersion: SessionState.currentFormatVersion, windows: [snapshot]))
    let originalKeys = defaults.persistentDomain(forName: suite)! as NSDictionary
    NSApp.delegate = prior
    prior.applicationDidFinishLaunching(launch)
    precondition(prior.windows.isEmpty && prior.languagePicker?.isVisible == true)
    prior.languagePicker?.performClose(nil)
    _ = prior.applicationShouldTerminate(NSApp)
    precondition(AppLanguage.saved(in: defaults) == nil && originalKeys.isEqual(defaults.persistentDomain(forName: suite)))
    print("PASS  Closing the language picker leaves the previous session and preferences intact")

    let manager = AppDelegate(defaults: defaults)
    NSApp.delegate = manager
    manager.openExternal([first])
    manager.applicationDidFinishLaunching(launch)
    _ = manager.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)
    manager.openExternal([second])
    precondition(originalKeys.isEqual(defaults.persistentDomain(forName: suite)))
    chooseLanguage(.english, in: manager)
    precondition(AppLanguage.saved(in: defaults) == .english)
    precondition(manager.windows.count == 2)
    waitUntil("both pending Finder opens") { manager.windows.allSatisfy { !$0.isLoading && $0.imageView.image != nil } }
    let a = manager.windows[0], b = manager.windows[1]
    precondition(a.currentURL == first && b.currentURL == second)
    precondition(manager.directions == directions && manager.favorites == prior.favorites)
    precondition(a.window.title == "1.tiff — KanTu" && b.window.title == "2.tiff — KanTu")
    precondition(NSApp.mainMenu?.items.contains { $0.title == "File" && $0.submenu?.title == "File" } == true)
    precondition(a.previousButton.toolTip == "Previous Image" && a.rangePicker.itemTitles.contains("Medium HDR"))
    precondition(a.gestures.stringValue.contains("Pinch") && a.sidebarArrow.toolTip!.contains("Hide"))
    print("PASS  First English launch, pending Finder opens, menu, gestures, tooltips and existing preferences")

    a.rotateRight()
    a.imageView.setZoom(2)
    a.toggleInfo()
    waitUntil("English inspector") { a.inspector.metadata != nil }
    let pixels = a.imageView.image
    let zoom = a.imageView.zoom
    b.startCrop()
    b.ratios.selectedSegment = 3
    b.changeRatio()
    let selection = b.cropView!.selection
    b.showSettings()
    waitUntil("English settings") { b.window.attachedSheet?.isVisible == true }
    let settings = b.window.attachedSheet as! GestureSettingsPanel
    let content = settings.contentView!
    func checkSettings(_ title: String) {
        content.layoutSubtreeIfNeeded()
        let labels = content.subviews.compactMap { $0 as? NSTextField }
        let controls = content.subviews.filter { $0 is NSButton || $0 is NSSegmentedControl || $0 is NSSwitch }
        precondition(labels.contains { $0.stringValue == title })
        for label in labels {
            precondition(content.bounds.contains(label.frame) && label.frame.width >= label.intrinsicContentSize.width)
            precondition(controls.allSatisfy { !label.frame.intersects($0.frame) }, label.stringValue)
        }
    }
    checkSettings("Viewing Settings")
    precondition(settings.languagePicker.selectedSegment == 1)
    switchLanguage(.simplifiedChinese, in: settings)
    checkSettings("浏览设置")
    precondition(a.window.title == "1.tiff — 看图" && b.cropLabel.stringValue.contains("裁切"))
    precondition(a.previousButton.toolTip == "上一张" && b.applyButton.title == "应用裁切")
    precondition(AppLanguage.saved(in: defaults) == .simplifiedChinese)
    switchLanguage(.english, in: settings)
    checkSettings("Viewing Settings")
    precondition(a.currentEdit?.turn == 1 && a.imageView.image === pixels && a.imageView.zoom == zoom)
    precondition(a.inspector.metadata != nil && !a.infoPanel.isHidden)
    precondition(b.cropView?.selection == selection && b.ratios.selectedSegment == 3)
    precondition(b.applyButton.title == "Apply Crop" && b.cropLabel.stringValue.hasPrefix("Crop"))
    precondition(b.ratios.subviews.compactMap { ($0 as? NSButton)?.title } == ["Free", "Original", "1:1", "4:3", "16:9"])
    precondition(manager.directions == directions && GestureDirections(defaults: defaults) == directions)
    settings.cancelOperation(nil)
    waitUntil("dismiss English settings") { b.window.attachedSheet == nil }
    b.cancelCrop()
    print("PASS  Live bilingual settings across windows preserve edits, zoom, photo info and crop selection")

    manager.saveSession()
    let restored = AppDelegate(defaults: defaults)
    NSApp.delegate = restored
    restored.applicationDidFinishLaunching(launch)
    precondition(restored.languagePicker == nil && restored.language == .english && restored.windows.count == 2)
    waitUntil("English session") { restored.windows.allSatisfy { !$0.isLoading && $0.imageView.image != nil } }
    precondition(Set(restored.windows.compactMap(\.currentURL)) == Set([first, second]))
    let empty = restored.newWindow()
    precondition(empty.window.title == "KanTu" && empty.imageView.placeholder.contains("Open a folder"))
    empty.window.setContentSize(NSSize(width: 300, height: 320))
    empty.open(folder.appendingPathComponent("unavailable-folder"))
    waitUntil("English error") { !empty.isLoading }
    precondition(empty.imageView.placeholder.contains("Can’t read"))
    for c in restored.windows + manager.windows { c.window.close() }
    print("PASS  English relaunch, restored session, welcome text and loading errors")

    // Simulate a language code this version cannot display, then check that
    // the saved session still opens when no explicit files were requested.
    defaults.set("unknown", forKey: "viewerLanguage")
    try prior.sessions.save(SessionState(formatVersion: SessionState.currentFormatVersion, windows: [snapshot]))
    let upgrade = AppDelegate(defaults: defaults)
    NSApp.delegate = upgrade
    upgrade.applicationDidFinishLaunching(launch)
    chooseLanguage(.english, in: upgrade)
    precondition(upgrade.windows.count == 1)
    let previous = upgrade.windows[0]
    waitUntil("upgrade session") { !previous.isLoading && previous.imageView.image != nil }
    precondition(previous.currentURL == second && !previous.sidebarVisible && previous.range == .standard)
    precondition(upgrade.favorites == prior.favorites)
    previous.window.close()
    print("PASS  Unsupported language prompts again and restores the saved image and view options")

    let panel = TextRecognitionPanel(language: .english)
    panel.frame.size = NSSize(width: 262, height: 200)
    panel.finish("Sample", live: true)
    panel.layoutSubtreeIfNeeded()
    for label in panel.subviews.compactMap({ $0 as? NSTextField }) where !label.isHidden {
        precondition(label.frame.width >= label.intrinsicContentSize.width, label.stringValue)
    }
    print("PASS  English Live Text hint fits the narrowest window")
}
