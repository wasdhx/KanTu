import AppKit
import CoreImage
import VisionKit
import ImageIO

private final class FlippedDocument: NSView {
    override var isFlipped: Bool { true }
}

// Dispatch test events inside our own window. Never post input to other apps.
final class Gesture: NSEvent {
    weak var testWindow: NSWindow?
    override var window: NSWindow? { testWindow }
    override var windowNumber: Int { testWindow?.windowNumber ?? 0 }
    var kind: NSEvent.EventType = .scrollWheel
    var amount: CGFloat = 0
    var point = NSPoint.zero
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var gesturePhase: NSEvent.Phase = .changed
    var momentum: NSEvent.Phase = []
    var natural = true
    var time: TimeInterval = 1
    override var type: NSEvent.EventType { kind }
    override var magnification: CGFloat { amount }
    override var locationInWindow: NSPoint { point }
    override var phase: NSEvent.Phase { gesturePhase }
    override var momentumPhase: NSEvent.Phase { momentum }
    override var scrollingDeltaX: CGFloat { dx }
    override var scrollingDeltaY: CGFloat { dy }
    override var deltaX: CGFloat { dx }
    override var deltaY: CGFloat { dy }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var isDirectionInvertedFromDevice: Bool { natural }
    override var timestamp: TimeInterval { time }
    override var clickCount: Int { 2 }
}

func close(_ x: CGFloat, _ y: CGFloat) -> Bool { abs(x - y) < 0.001 }

@MainActor
func waitUntil(_ description: String, seconds: TimeInterval = 8, _ ready: () -> Bool) {
    let timeout = Date().addingTimeInterval(seconds)
    while !ready() && Date() < timeout {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(ready(), description)
}

func writeGIF(_ url: URL, delays: [Double], repeats: Int?) {
    let out = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, delays.count, nil)!
    if let repeats {
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: repeats]] as CFDictionary)
    }
    for (index, delay) in delays.enumerated() {
        let ctx = CGContext(data: nil, width: 144, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: index == 0 ? 1 : 0, green: index == 1 ? 1 : 0, blue: index == 2 ? 1 : 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 144, height: 96))
        CGImageDestinationAddImage(out, ctx.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    precondition(CGImageDestinationFinalize(out))
}

@MainActor
func testViewer() throws {
    let app = NSApplication.shared
    let suite = "test.viewer." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let data = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.tiffRepresentation!
    for name in ["1.tiff", "2.tiff", "10.tiff"] {
        try data.write(to: folder.appendingPathComponent(name))
    }

    let manager = AppDelegate(defaults: defaults)
    app.delegate = manager
    manager.openExternal([folder.appendingPathComponent("1.tiff")])
    let launch = Notification(name: NSApplication.didFinishLaunchingNotification)
    manager.applicationDidFinishLaunching(launch)
    precondition(manager.windows.isEmpty && AppLanguage.saved(in: defaults) == nil)
    chooseLanguage(.simplifiedChinese, in: manager)
    precondition(AppLanguage.saved(in: defaults) == .simplifiedChinese)
    let viewer = manager.windows[0]
    func loaded(_ c: ViewerController) { waitUntil("image load") { !c.isLoading && c.imageView.image != nil } }
    loaded(viewer)
    viewer.window.contentView!.layoutSubtreeIfNeeded()
    viewer.window.display()
    let view = viewer.imageView
    let event = Gesture()
    event.testWindow = viewer.window
    event.point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    func scroll(_ x: CGFloat, _ y: CGFloat = 0, _ phase: NSEvent.Phase = .began, momentum: NSEvent.Phase = []) {
        event.kind = .scrollWheel
        event.time += 0.01
        event.gesturePhase = phase
        event.momentum = momentum
        event.dx = x
        event.dy = y
        viewer.window.sendEvent(event)
    }
    func pinch(_ amount: CGFloat, _ phase: NSEvent.Phase) {
        event.kind = .magnify
        event.amount = amount
        event.gesturePhase = phase
        viewer.window.sendEvent(event)
    }

    precondition(view.image != nil && view.bounds.width > 0 && view.bounds.height > 0)
    precondition(viewer.files.map(\.lastPathComponent) == ["1.tiff", "2.tiff", "10.tiff"])
    precondition(viewer.index == 0 && viewer.status.stringValue.contains("1 / 3"))
    print("PASS  Open on launch and natural sort")

    scroll(100)
    precondition(viewer.index == 0)
    scroll(-20)
    scroll(-12, 1, .changed)
    precondition(viewer.index == 0)
    scroll(-20, 1, .changed)
    scroll(-400, 1, .changed)
    scroll(0, 0, .ended)
    scroll(-300, 0, [], momentum: .changed)
    precondition(viewer.index == 1)
    scroll(80)
    precondition(viewer.index == 0)
    scroll(-18, -40)
    scroll(-200, 0, .changed)
    scroll(0, 0, .ended)
    scroll(-35)
    scroll(-50, 0, .cancelled)
    precondition(viewer.index == 0)
    event.natural = false
    scroll(65)
    precondition(viewer.index == 1)
    event.natural = true
    scroll(60, 0, [])
    event.time += 0.4
    scroll(60, 0, [])
    precondition(viewer.index == 0)
    event.kind = .swipe
    event.dx = 1
    view.swipe(with: event)
    precondition(viewer.index == 1)
    event.dx = -1
    view.swipe(with: event)
    precondition(viewer.index == 0)
    print("PASS  One image per stroke, edge, momentum, vertical, cancel and scroll direction")

    // Inspect the highlighted system button, including its actual glyph. No
    // clicks are sent to the OS or to a user's window.
    let red = viewer.window.standardWindowButton(.closeButton)!
    func checkTitleRow(_ c: ViewerController) {
        let root = c.window.contentView!
        root.layoutSubtreeIfNeeded()
        let native = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
            c.window.standardWindowButton($0)!
        }
        let controls = c.cropView == nil ? Array(c.normalBars.prefix(4)) + [c.compactOpen] : Array(c.cropBars.prefix(3))
        let axis = native[0].convert(native[0].bounds, to: root).midY
        for item in native + controls where !item.isHidden {
            let rect = item.convert(item.bounds, to: root)
            if c.cropView != nil && item === c.cropBars[1] && root.bounds.width < 650 {
                precondition(root.bounds.contains(rect) && rect.maxY < axis - 20)
                continue
            }
            precondition(abs(rect.midY - axis) * c.window.backingScaleFactor <= 0.5,
                         "Title row offset: \(rect.midY - axis) pt, window: \(root.bounds)")
            precondition(root.bounds.contains(rect))
        }
        print("PASS  Title row at \(root.bounds.maxY - axis) pt, \(Int(root.bounds.width)) × \(Int(root.bounds.height)), crop=\(c.cropView != nil)")
    }
    checkTitleRow(viewer)
    red.highlight(true)
    viewer.window.displayIfNeeded()
    let bitmap = red.bitmapImageRepForCachingDisplay(in:red.bounds)!
    red.cacheDisplay(in:red.bounds,to:bitmap)
    red.highlight(false)
    var ink: [NSPoint] = []
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
            guard let c=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else {continue}
            if c.alphaComponent > 0.95 && c.redComponent < 0.75 && c.greenComponent < 0.18 {
                ink.append(NSPoint(x:CGFloat(x)+0.5,y:CGFloat(y)+0.5))
            }
        }
    }
    if !ink.isEmpty {
        let dx = ink.reduce(0) { $0+$1.x }/CGFloat(ink.count) - CGFloat(bitmap.pixelsWide)/2
        let dy = ink.reduce(0) { $0+$1.y }/CGFloat(ink.count) - CGFloat(bitmap.pixelsHigh)/2
        precondition(abs(dx)<=0.5 && abs(dy)<=0.5)
        print("PASS  Native close glyph \(bitmap.pixelsWide)×\(bitmap.pixelsHigh), offset \(dx), \(dy) px")
    }

    var directions = GestureDirections()
    precondition(manager.directions == directions)
    viewer.showSettings()
    waitUntil("settings sheet") { viewer.window.attachedSheet?.isVisible == true }
    let settings = viewer.window.attachedSheet as! GestureSettingsPanel
    let content = settings.contentView!
    content.layoutSubtreeIfNeeded()
    let switches = content.subviews.compactMap { $0 as? NSSwitch }
    precondition(switches.count == 4 && settings.followSwitch.state == .on)
    precondition(switches.filter { $0 !== settings.followSwitch }.allSatisfy { $0.state == .off })
    precondition(!settings.gaps.isEnabled)
    let labels = content.subviews.compactMap { $0 as? NSTextField }
    precondition(labels.allSatisfy { content.bounds.contains($0.frame) && $0.frame.width >= $0.intrinsicContentSize.width })
    precondition(switches.allSatisfy { control in
        content.bounds.contains(control.frame) && labels.allSatisfy { !$0.frame.intersects(control.frame) }
    })
    settings.cancelOperation(nil)
    waitUntil("close settings") { viewer.window.attachedSheet == nil }
    print("PASS  Settings sheet shows all four switches and full labels")

    directions.reversePaging = true
    manager.applyDirections(directions)
    scroll(90)
    scroll(120, 0, .changed)
    scroll(120, 0, [], momentum: .changed)
    precondition(viewer.index == 1)
    scroll(-90)
    precondition(viewer.index == 0)
    event.kind = .swipe
    event.dx = -1
    view.swipe(with: event)
    precondition(viewer.index == 1)
    event.dx = 1
    view.swipe(with: event)
    precondition(viewer.index == 0)
    directions.reversePaging = false
    manager.applyDirections(directions)
    print("PASS  Optional reversal works with both precise scroll and native swipe")

    loaded(viewer)
    let initial = view.imageRect
    let point = NSPoint(x: view.bounds.midX + 20, y: view.bounds.midY + 35)
    event.point = view.convert(point, to: nil)
    pinch(0, .began)
    scroll(-90)
    precondition(viewer.index == 0)
    pinch(0.6, .changed)
    pinch(0.25, .changed)
    pinch(0, .ended)
    let enlarged = view.imageRect
    precondition(close(view.zoom, 2))
    precondition(close(point.x - enlarged.minX, 2 * (point.x - initial.minX)))
    precondition(close(point.y - enlarged.minY, 2 * (point.y - initial.minY)))
    precondition(viewer.gestures.stringValue.contains("平移"))
    viewer.toggleFavorite()
    precondition(close(view.zoom, 2) && manager.favorites.count == 1)
    // Use the movement of content in an ordinary flipped NSScrollView as
    // the reference, instead of guessing physical direction from a sign.
    let reference = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    let referenceWindow = NSWindow(contentRect: reference.frame, styleMask: [.titled], backing: .buffered, defer: false)
    referenceWindow.contentView = reference
    let document = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 1600, height: 1400))
    reference.documentView = document
    reference.hasHorizontalScroller = true
    reference.hasVerticalScroller = true
    reference.layoutSubtreeIfNeeded()
    reference.contentView.scroll(to: NSPoint(x: 500, y: 500))
    reference.reflectScrolledClipView(reference.contentView)
    // Let AppKit finish ordering the reference window before its first scroll.
    referenceWindow.center()
    referenceWindow.makeKeyAndOrderFront(nil)
    defer { referenceWindow.orderOut(nil) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    for (dx, dy) in [(0, -30), (0, 30), (-20, 0), (20, 0)] {
        let before = view.imageRect.origin
        let start = document.visibleRect.origin
        scroll(CGFloat(dx), CGFloat(dy), [])
        let sample = Gesture()
        sample.testWindow = referenceWindow
        sample.point = NSPoint(x: reference.bounds.midX, y: reference.bounds.midY)
        sample.time = ProcessInfo.processInfo.systemUptime
        sample.gesturePhase = []
        sample.dx = CGFloat(dx)
        sample.dy = CGFloat(dy)
        reference.scrollWheel(with: sample)
        // A scroll animation can span several frames. Wait for the requested
        // distance without assuming which direction the document moved.
        waitUntil("native scroll by \(dx), \(dy)") {
            let position = document.visibleRect.origin
            return close(abs(start.x - position.x), CGFloat(abs(dx))) &&
                   close(abs(start.y - position.y), CGFloat(abs(dy)))
        }
        let end = document.visibleRect.origin
        precondition(start != end)
        precondition(close(view.imageRect.minY - before.y, start.y - end.y), "vertical movement \(view.imageRect.minY - before.y) vs \(start.y - end.y)")
        precondition(close(view.imageRect.minX - before.x, start.x - end.x), "horizontal movement \(view.imageRect.minX - before.x) vs \(start.x - end.x)")
    }
    directions.reverseVerticalPan = true
    manager.applyDirections(directions)
    let start = view.imageRect.origin
    scroll(12, -18)
    precondition(close(view.imageRect.minX - start.x, 12) && close(view.imageRect.minY - start.y, 18))
    scroll(-12, 18)
    directions.reverseVerticalPan = false
    manager.applyDirections(directions)
    print("PASS  Pan follows native scroll view on both axes, optional vertical reversal is independent")
    scroll(-10000, -10000)
    precondition(viewer.index == 0 && close(view.imageRect.maxX, view.bounds.maxX) && close(view.imageRect.maxY, view.bounds.maxY))
    scroll(10000, 10000)
    precondition(close(view.imageRect.minX, 0) && close(view.imageRect.minY, 0))
    pinch(5, .began)
    precondition(view.zoom == 8)
    pinch(-0.99, .changed)
    pinch(0, .ended)
    precondition(view.zoom == 1 && view.imageRect == initial)
    precondition(viewer.gestures.stringValue.contains("翻页"))
    print("PASS  Cursor anchor, panning bounds, zoom limits and fit")

    event.kind = .smartMagnify
    view.smartMagnify(with: event)
    precondition(view.zoom == 2)
    event.kind = .leftMouseDown
    view.mouseDown(with: event)
    precondition(view.zoom == 1)
    viewer.zoomOut()
    precondition(close(view.zoom, 0.8))
    viewer.zoomIn()
    precondition(close(view.zoom, 1))
    viewer.zoomIn()
    viewer.next()
    loaded(viewer)
    precondition(view.zoom == 1 && viewer.index == 1)
    viewer.toggleFavorite()
    precondition(AppDelegate(defaults: defaults).favorites.count == 2)
    viewer.showFavorites()
    loaded(viewer)
    precondition(viewer.favoritesMode && viewer.index == 0)
    scroll(-90)
    precondition(viewer.index == 1 && viewer.window.title.contains("2.tiff"))
    scroll(-90)
    precondition(viewer.index == 1)
    scroll(80)
    precondition(viewer.index == 0)
    viewer.toggleFavorite()
    loaded(viewer)
    precondition(viewer.files.count == 1 && viewer.window.title.contains("2.tiff"))
    print("PASS  Smart zoom, double-click, toolbar, saved favorites and paging in favorites")

    let narrow = ImageView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
    narrow.image = NSImage(size: NSSize(width: 300, height: 1000))
    narrow.setZoom(2)
    narrow.scrollWheel(with: event)
    precondition(close(narrow.imageRect.midX, 400))
    narrow.setFrameSize(NSSize(width: 500, height: 700))
    precondition(close(narrow.imageRect.midX, 250))
    narrow.image = nil
    precondition(narrow.zoom == 1)
    print("PASS  Portrait centering and resize")

    viewer.open(folder.appendingPathComponent("2.tiff"))
    loaded(viewer)
    let expected = viewer.files
    precondition(viewer.index == 1 && viewer.sidebar.selectedIndex == 1)
    waitUntil("both adjacent images preloaded") {
        [expected[0], expected[2]].allSatisfy { viewer.pipeline.isCached($0, hdr: viewer.hdrEnabled) }
    }
    for i in 0..<100 { viewer.go(to: i % 3) }
    viewer.go(to: 2)
    loaded(viewer)
    precondition(viewer.index == 2 && viewer.sidebar.selectedIndex == 2)
    precondition(viewer.currentURL?.lastPathComponent == "10.tiff")
    viewer.actualSize()
    precondition(view.isActualSize && close(view.pixelScale, 1))
    let originalBacking = view.convertToBacking(view.imageRect)
    precondition(close(originalBacking.width, 64) && close(originalBacking.height, 64))
    let withSidebar = view.bounds.width
    func clickSidebarArrow() {
        let root = viewer.window.contentView!
        root.layoutSubtreeIfNeeded()
        let arrow = viewer.sidebarArrow!
        let point = arrow.convert(NSPoint(x: arrow.bounds.midX, y: arrow.bounds.midY), to: nil)
        precondition(!viewer.sidebarHandle.isHidden && root.hitTest(point) === arrow)
        precondition(!viewer.sidebarVisible || !viewer.sidebarHandle.frame.intersects(viewer.sidebar.frame))
        arrow.performClick(nil)
    }
    viewer.wakeControls()
    clickSidebarArrow()
    precondition(!viewer.sidebarVisible && close(view.bounds.width, withSidebar) && viewer.sidebar.isHidden)
    precondition(defaults.bool(forKey: "viewerSidebarHidden"))
    precondition(viewer.sidebarArrow.toolTip?.contains("展开") == true)
    precondition(viewer.controlsHidden && viewer.normalBars.allSatisfy(\.isHidden))
    precondition(viewer.sidebarHandle.isHidden)
    viewer.mouseActivity()
    precondition(viewer.sidebar.isHidden && !viewer.sidebarHandle.isHidden)
    precondition(close(view.convertToBacking(view.imageRect).width, 64))
    clickSidebarArrow()
    precondition(!defaults.bool(forKey: "viewerSidebarHidden"))
    precondition(viewer.sidebarArrow.toolTip?.contains("收起") == true)
    precondition(viewer.sidebar.selectedIndex == 2)
    print("PASS  Preload, rapid navigation, thumbnails, sidebar toggle and 1:1 backing pixels")

    let folder2 = folder.appendingPathComponent("second", isDirectory: true)
    try FileManager.default.createDirectory(at: folder2, withIntermediateDirectories: true)
    for name in ["a.tiff","b.tiff"] { try data.write(to: folder2.appendingPathComponent(name)) }
    let second = manager.newWindow()
    second.open(folder2)
    loaded(second)
    second.next()
    loaded(second)
    precondition(second.index == 1 && viewer.index == 2)
    second.toggleFavorite()
    viewer.showFavorites()
    loaded(viewer)
    precondition(viewer.files.count == 2)
    viewer.next()
    loaded(viewer)
    precondition(viewer.currentURL?.lastPathComponent == "b.tiff")
    second.toggleFavorite()
    loaded(viewer)
    precondition(viewer.files.count == 1 && viewer.index == 0)
    second.toggleFavorite()
    viewer.next()
    loaded(viewer)
    viewer.open(folder)
    loaded(viewer)
    precondition(viewer.currentURL?.lastPathComponent == "10.tiff")
    viewer.showFavorites()
    loaded(viewer)
    precondition(viewer.currentURL?.lastPathComponent == "b.tiff")
    second.open(folder.appendingPathComponent("1.tiff"))
    loaded(second)
    precondition(second.index == 0)
    second.open(folder2)
    loaded(second)
    precondition(second.index == 1)
    print("PASS  Independent windows, shared favorites, per-folder and favorites history, explicit file priority")

    second.actualSize()
    second.toggleSidebar()
    directions.reverseVerticalPan = true
    directions.reversePaging = true
    manager.applyDirections(directions)
    precondition(manager.windows.allSatisfy { $0.imageView.directions == directions })
    manager.saveSession()
    let restored = AppDelegate(defaults: defaults)
    app.delegate = restored
    restored.applicationDidFinishLaunching(launch)
    precondition(restored.languagePicker == nil && restored.language == .simplifiedChinese)
    precondition(restored.windows.count == 2)
    precondition(restored.windows.allSatisfy { $0.imageView.directions == directions })
    print("PASS  Gesture settings apply to other windows and survive relaunch")
    for window in restored.windows { loaded(window) }
    let restoredFavorites = restored.windows.first { $0.favoritesMode }!
    let restoredFolder = restored.windows.first { !$0.favoritesMode }!
    precondition(restoredFavorites.index == 1 && restoredFolder.index == 1)
    precondition(restoredFolder.imageView.isActualSize && !restoredFolder.sidebarVisible)
    precondition(restoredFavorites.sidebarVisible)
    let duplicate = restored.newWindow(restoring: restoredFolder.captureSessionState(), duplicate: true)
    loaded(duplicate)
    precondition(duplicate.imageView.isActualSize && duplicate.index == 1)
    duplicate.previous()
    loaded(duplicate)
    precondition(duplicate.index == 0 && restoredFolder.index == 1)
    duplicate.window.close()
    precondition(restored.windows.count == 2)
    print("PASS  Session restoration, duplicate and close")

    if #available(macOS 15, *) {
        let hdrURL = folder2.appendingPathComponent("wide.heic")
        let patch = CIImage(color: CIColor(red: 2.5, green: 2, blue: 1.5)).cropped(to: CGRect(x: 0, y: 0, width: 4096, height: 1024))
        try CIContext().writeHEIF10Representation(of: patch, to: hdrURL, colorSpace: CGColorSpace(name: CGColorSpace.itur_2100_PQ)!)
        second.open(hdrURL)
        loaded(second)
        precondition(second.isHDR && second.hdrEnabled && second.previewOriginalSize != nil)
        second.actualSize()
        waitUntil("HDR full resolution") { second.originalTask == nil }
        precondition(second.isHDR && second.sourcePixels?.width == 4096)
        second.rangePicker.selectItem(at: 2)
        second.changeRange()
        loaded(second)
        waitUntil("SDR full resolution") { second.originalTask == nil }
        precondition(!second.isHDR && !second.hdrEnabled && second.imageView.isActualSize)
        second.rangePicker.selectItem(at: 1)
        second.changeRange()
        loaded(second)
        waitUntil("constrained HDR full resolution") { second.originalTask == nil }
        precondition(second.isHDR && second.imageView.constrainedHDR && second.imageView.isActualSize)
        print("PASS  PQ HDR, SDR decoding, constrained HDR and preserved zoom")
    }
    let broken = folder2.appendingPathComponent("bad.jpg")
    try Data([0, 1, 2]).write(to: broken)
    second.open(broken)
    waitUntil("broken file") { !second.isLoading }
    precondition(second.imageView.image == nil && second.status.stringValue.contains("无法打开"))
    second.open(folder)
    second.open(folder2.appendingPathComponent("a.tiff"))
    loaded(second)
    precondition(second.currentURL?.lastPathComponent == "a.tiff")
    print("PASS  Unreadable file and rapid directory replacement")

    let landscapeFolder = folder.appendingPathComponent("Scenery", isDirectory: true)
    try FileManager.default.createDirectory(at: landscapeFolder, withIntermediateDirectories: true)
    let landscapes = ["Big Sur Aerial", "Big Sur Mountains", "Big Sur Coastline", "Big Sur Road",
                      "Big Sur Shore Rocks", "Big Sur Waters Edge", "Catalina Clouds", "Catalina Coast",
                      "Catalina Evening", "Catalina Rock", "Catalina Shoreline", "Catalina Silhouette",
                      "Catalina Sunset"]
    let wallpapers = URL(fileURLWithPath: "/System/Library/Desktop Pictures/.thumbnails/", isDirectory: true)
    for (i, name) in landscapes.enumerated() {
        let source = wallpapers.appendingPathComponent(name + ".heic")
        if FileManager.default.isReadableFile(atPath: source.path) {
            try FileManager.default.copyItem(at: source, to: landscapeFolder.appendingPathComponent("\(i).heic"))
        } else {
            try data.write(to: landscapeFolder.appendingPathComponent("\(i).tiff"))
        }
    }
    if !second.sidebarVisible { second.toggleSidebar() }
    second.open(landscapeFolder)
    loaded(second)
    let scenes = second.files
    precondition(scenes.count == landscapes.count)
    let strip = second.sidebar.subviews.compactMap { $0 as? NSScrollView }.first!
    let table = strip.documentView as! NSTableView
    func centered(_ index: Int) {
        let rowCenter = table.convert(table.rect(ofRow: index), to: second.sidebar).midY
        precondition(abs(rowCenter - second.sidebar.bounds.midY) <= 0.5,
                     "row \(index) at \(rowCenter), center \(second.sidebar.bounds.midY)")
    }
    func checkCache(_ index: Int) {
        loaded(second)
        second.window.contentView!.layoutSubtreeIfNeeded()
        precondition(second.currentURL == scenes[index] && second.sidebar.selectedIndex == index)
        centered(index)
        let visible = scenes.indices.filter { table.rect(ofRow: $0).intersects(strip.contentView.bounds) }
        let wanted = (visible.first! - 2)...(visible.last! + 2)
        precondition(second.sidebar.visibleRows == visible.first!..<(visible.last! + 1))
        waitUntil("cache centered at \(index)") {
            scenes.indices.allSatisfy { i in
                second.pipeline.isCached(scenes[i], hdr: second.hdrEnabled) == wanted.contains(i)
            }
        }
        for i in visible {
            let cell = table.view(atColumn: 0, row: i, makeIfNecessary: true) as! NSTableCellView
            cell.layoutSubtreeIfNeeded()
            let photo = cell.imageView!.superview!
            let inset = (cell.bounds.width - photo.frame.width) / 2
            precondition(close(inset, i == index ? 4 : 15), "wrong thumbnail size at \(i), selected \(index)")
            precondition(close(photo.alphaValue, i == index ? 1 : 0.60), "wrong thumbnail opacity at \(i)")
        }
    }
    checkCache(0)
    second.go(to: 6)
    checkCache(6)
    let displayed = second.imageView.image
    second.actualSize()
    second.window.setContentSize(NSSize(width: 1100, height: 420))
    checkCache(6)
    checkTitleRow(second)
    let shortCount = second.sidebar.visibleRows!.count
    second.window.setContentSize(NSSize(width: 1100, height: 820))
    checkCache(6)
    checkTitleRow(second)
    precondition(second.sidebar.visibleRows!.count > shortCount)
    second.toggleSidebar()
    waitUntil("hidden sidebar uses a three-image radius") {
        scenes.indices.allSatisfy { i in
            second.pipeline.isCached(scenes[i], hdr: second.hdrEnabled) == (abs(i - 6) <= 3)
        }
    }
    second.toggleSidebar()
    checkCache(6)
    precondition(second.imageView.isActualSize && second.imageView.image === displayed)
    print("PASS  Sidebar height controls preloading, with two extra rows per side and preserved zoom")

    let clickPoint = table.convert(NSPoint(x: table.bounds.midX, y: table.rect(ofRow: 8).midY), to: nil)
    let hit = second.window.contentView!.hitTest(clickPoint)
    precondition(hit?.isDescendant(of: table) == true, "thumbnail hit \(String(describing: hit))")
    let click = NSEvent.mouseEvent(with: .leftMouseDown, location: clickPoint, modifierFlags: [],
                                   timestamp: 1, windowNumber: second.window.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    table.mouseDown(with: click)
    checkCache(8)
    let wheel = Gesture()
    wheel.dy = table.rowHeight * 2
    wheel.gesturePhase = .began
    strip.scrollWheel(with: wheel)
    checkCache(6)
    print("PASS  Only the centered thumbnail is enlarged at full opacity after clicks and scrolling")
    precondition(ImagePipeline.neighbors(in: scenes, at: 6, movingBackward: true)
                 == [5, 7, 4, 8, 3, 9].map { scenes[$0] })
    for row in [9, 8, 7, 4, 5] {
        precondition(second.pipeline.isCached(scenes[row], hdr: second.hdrEnabled))
        second.go(to: row)
        checkCache(row)
    }
    second.go(to: 12)
    checkCache(12)
    for i in 0..<100 { second.go(to: i * 7 % scenes.count) }
    second.go(to: 4)
    checkCache(4)
    print("PASS  Visible photos plus buffer, warm jumps, reversal, centered edges and 100 rapid jumps")

    let original = scenes[4]
    let bytesBefore = try Data(contentsOf:original)
    let fullSize = second.imageView.image!.size
    second.rotateLeft()
    precondition(second.imageView.image!.size == NSSize(width:fullSize.height,height:fullSize.width))
    second.startCrop()
    checkTitleRow(second)
    precondition(!second.cropBars[0].isHidden && second.sidebar.isHidden)
    precondition(second.sidebarHandle.isHidden)
    if #available(macOS 26, *) {
        precondition(second.cropBars[3] is NSGlassEffectView)
    }
    let presets = second.ratios.subviews.compactMap { $0 as? NSButton }
    precondition(presets.count == 5 && presets.allSatisfy { !$0.isBordered })
    presets.first { $0.title == "1:1" }!.performClick(nil)
    precondition(second.ratios.selectedSegment == 2)
    let box = second.cropView!.selection
    precondition(box.width == box.height)
    second.applyCrop()
    precondition(second.imageView.image!.size == box.size)
    let copy = folder.appendingPathComponent("copy.png")
    let pixels = second.imageView.image!.cgImage(forProposedRect:nil,context:nil,hints:nil)!
    try ViewerController.writeCopy(pixels,to:copy,original:original)
    precondition(NSImage(contentsOf:copy)!.size == box.size)
    do {
        try ViewerController.writeCopy(pixels,to:original,original:original)
        preconditionFailure("must not overwrite source")
    } catch {}
    let bytesAfter = try Data(contentsOf:original)
    precondition(bytesAfter == bytesBefore)
    second.go(to:5)
    loaded(second)
    second.go(to:4)
    loaded(second)
    precondition(second.imageView.image!.size == box.size)
    second.resetEdits()
    precondition(second.imageView.image!.size == fullSize)
    second.startCrop()
    second.cancelCrop()
    precondition(second.currentEdit?.changed == false && second.cropView == nil)
    for turn in 0...3 {
        var edit = PhotoEdit(CGSize(width:600,height:400))
        edit.turn = turn
        edit.crop(CGRect(x:20,y:10,width:160,height:100))
        precondition(edit.size == CGSize(width:160,height:100))
        let xs = [20,10,420,490], ys = [10,220,290,20]
        precondition(edit.region.origin == CGPoint(x:xs[turn],y:ys[turn]))
    }
    print("PASS  Rotation, crop and cancel, editing across pages, original unchanged and PNG export")

    func key(_ code:UInt16, repeating: Bool = false) {
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:1,
             windowNumber:second.window.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:repeating,keyCode:code)!
        precondition(second.window.performKeyEquivalent(with:event))
    }
    let favoritesBefore = manager.favorites
    let hearts = { second.window.contentView!.subviews.compactMap { $0 as? HeartFeedback } }
    key(49)
    key(49, repeating: true)
    precondition(hearts().isEmpty)
    key(49)
    key(49)
    key(49)
    precondition(hearts().count == 3 && manager.favorites.count == favoritesBefore.count + 1)
    precondition(manager.favorites.contains(original.standardizedFileURL.path))
    second.toggleFavorite()
    precondition(manager.favorites == favoritesBefore)
    key(34)
    waitUntil("metadata for current photo") { second.inspector.metadata != nil }
    precondition(second.inspector.url == original)
    precondition(second.inspector.metadata?.fileBytes == Int64(bytesBefore.count))
    key(124)
    loaded(second)
    precondition(hearts().isEmpty && !second.infoPanel.isHidden)
    waitUntil("metadata after paging") { second.inspector.metadata != nil }
    precondition(second.inspector.url == second.currentURL)
    let nextFile = try Data(contentsOf: scenes[5])
    precondition(second.inspector.metadata?.fileBytes == Int64(nextFile.count))
    precondition(second.inspector.metadata?.fileSizeText(in: second.language) != nil)
    key(34)
    print("PASS  File size follows the current photo and equals the original file length")
    precondition(second.infoPanel.isHidden)
    print("PASS  Double-space, overlapping hearts, idempotent favorites and inspector paging")
    precondition(second.index == 5 && second.controlsHidden && !second.sidebar.isHidden)
    precondition(second.sidebar.selectedIndex == 5 && second.sidebarHandle.isHidden)
    key(123)
    loaded(second)
    precondition(second.index == 4 && second.controlsHidden && second.normalBars.allSatisfy(\.isHidden))
    precondition(second.sidebar.selectedIndex == 4 && second.sidebar.alphaValue == 1)
    precondition(second.window.standardWindowButton(.closeButton)!.isHidden)
    second.mouseActivity()
    precondition(!second.controlsHidden && !second.sidebar.isHidden)
    checkTitleRow(second)
    key(49)
    waitUntil("single space after double tap interval") { second.manualImmersion }
    second.mouseActivity()
    precondition(second.manualImmersion && second.controlsHidden && second.sidebar.isHidden)
    for (i, code) in [124, 125, 126, 123].enumerated() {
        key(UInt16(code), repeating: i > 0)
        precondition(second.controlsHidden && !second.manualImmersion)
        precondition(second.sidebarVisible && !second.sidebar.isHiddenOrHasHiddenAncestor)
        precondition(second.sidebar.selectedIndex == second.index && second.sidebar.alphaValue == 1)
        precondition(second.normalBars.allSatisfy(\.isHidden))
    }
    loaded(second)
    precondition(second.index == 4 && !second.sidebar.isHidden)
    print("PASS  Arrow keys restore pinned preview after manual immersion, including auto-repeat")
    key(49)
    key(53)
    precondition(!second.controlsHidden)
    waitUntil("three second idle") { second.controlsHidden }
    precondition(second.sidebarHandle.isHidden && !second.sidebar.isHidden && second.sidebar.alphaValue == 1)
    key(17)
    precondition(second.controlsHidden && second.sidebar.isHidden && !second.sidebarVisible)
    key(17)
    precondition(second.controlsHidden && !second.sidebar.isHidden && second.sidebarVisible)
    key(17)
    key(124)
    loaded(second)
    precondition(second.controlsHidden && second.sidebar.isHidden && second.sidebarHandle.isHidden)
    print("PASS  Persistent sidebar during keyboard paging and idle, independent toggle in immersion")
    second.mouseActivity()
    precondition(!second.controlsHidden && second.sidebar.isHidden && !second.sidebarHandle.isHidden)
    second.sidebarButton.performClick(nil)
    precondition(!second.sidebar.isHidden && second.sidebar.selectedIndex == 5)
    second.sidebarButton.performClick(nil)
    precondition(second.controlsHidden && second.sidebar.isHidden && second.sidebarHandle.isHidden)
    precondition(second.normalBars.allSatisfy(\.isHidden))
    key(125)
    key(126)
    loaded(second)
    precondition(second.index == 5 && second.controlsHidden && second.sidebar.isHidden)
    key(17)
    precondition(!second.sidebar.isHidden && second.controlsHidden)
    print("PASS  Closing preview immediately hides controls and stays immersive through paging")
    key(123)
    loaded(second)
    second.mouseActivity()
    print("PASS  Manual preview arrow, T shortcut, toolbar, keyboard paging and mouse wake")
    print("PASS  Immersive keyboard paging, manual lock, timed hiding and mouse wake")
    checkCache(4)

    // A cached neighbor that changes on disk must not serve stale pixels.
    try Data([0, 1, 2]).write(to: scenes[7], options: .atomic)
    second.go(to: 7)
    waitUntil("changed neighbor") { !second.isLoading }
    precondition(second.imageView.image == nil && second.status.stringValue.contains("无法打开"))
    precondition(ImagePreloadCache.neighborLimit(pixelCost: 96, budget: 768) >= 6)
    precondition(ImagePreloadCache.neighborLimit(pixelCost: 192, budget: 768) == 3)
    precondition(ImagePreloadCache.neighborLimit(pixelCost: 769, budget: 768) == 0)
    print("PASS  File replacement after preload and large-image budget")

    // Exercise recognition with generated text and a blank control. Do not touch the general pasteboard.
    key(37)
    precondition(second.recognition == nil)
    let cards = folder.appendingPathComponent("OCR")
    try FileManager.default.createDirectory(at: cards, withIntermediateDirectories: true)
    let card = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1500, pixelsHigh: 960,
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: card)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 1500, height: 960).fill()
    for (i, line) in ["春日摄影展", "Spring Photography", "开放时间 09:00", "入场免费", "Ticket 2026"].enumerated() {
        (line as NSString).draw(at: NSPoint(x: 160, y: 710 - i * 125), withAttributes: [
            .font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black,
        ])
    }
    NSGraphicsContext.restoreGraphicsState()
    try data.write(to: cards.appendingPathComponent("2.tiff"))
    let photo = cards.appendingPathComponent("1.png")
    try card.representation(using: .png, properties: [:])!.write(to: photo)
    second.open(photo)
    loaded(second)
    key(37)
    precondition(second.recognition != nil && second.sidebar.isHidden && viewer.recognition == nil)
    key(124)
    loaded(second)
    precondition(second.recognition == nil && second.imageView.textOverlay == nil && second.controlsHidden)
    key(37)
    waitUntil("blank recognition", seconds: 45) { second.recognitionTask == nil }
    let isolated = NSPasteboard.withUniqueName()
    defer { isolated.releaseGlobally() }
    precondition(second.recognition?.panel.textView.string == "")
    precondition(!second.copyRecognizedText(to: isolated))
    key(53)
    precondition(second.recognition == nil && !second.sidebar.isHidden)
    key(123)
    loaded(second)
    second.wakeControls()
    second.editButtons.last!.performClick(nil)
    waitUntil("recognition", seconds: 45) { second.recognitionTask == nil }
    let panel = second.recognition!.panel
    let result = panel.textView.string
    precondition(result.contains("摄影展") && result.contains("Spring") && result.contains("2026"), result)
    precondition(second.copyRecognizedText(to: isolated) && isolated.string(forType: .string) == result)
    if #available(macOS 14, *), let overlay = second.imageView.textOverlay as? ImageAnalysisOverlayView {
        overlay.selectedRanges = [overlay.text.range(of: "Spring")!]
        waitUntil("live selection") { overlay.hasActiveTextSelection }
        precondition(second.copyRecognizedText(to: isolated) && isolated.string(forType: .string) == "Spring")
        overlay.resetSelection()
    }
    panel.selectAllText()
    panel.textView.setSelectedRange((result as NSString).range(of: "摄影展"))
    precondition(second.copyRecognizedText(to: isolated) && isolated.string(forType: .string) == "摄影展")
    let selectedText = panel.textView.selectedRange()
    second.showSettings()
    waitUntil("OCR settings") { second.window.attachedSheet?.isVisible == true }
    let ocrSettings = second.window.attachedSheet as! GestureSettingsPanel
    switchLanguage(.english, in: ocrSettings)
    precondition(panel.textView.string == result && panel.textView.selectedRange() == selectedText)
    precondition(panel.subviews.compactMap { $0 as? NSButton }.contains { $0.title == "Copy All" })
    switchLanguage(.simplifiedChinese, in: ocrSettings)
    ocrSettings.cancelOperation(nil)
    waitUntil("dismiss OCR settings") { second.window.attachedSheet == nil }
    print("PASS  Switching the interface language preserves recognized text and selection")
    var top = second.currentEdit!
    top.crop(CGRect(x: 0, y: 0, width: 1500, height: 420))
    second.displayEdit(top)
    precondition(second.recognition == nil && second.imageView.textOverlay == nil)
    key(37)
    waitUntil("recognize applied crop", seconds: 45) { second.recognitionTask == nil }
    let excerpt = second.recognition!.panel.textView.string
    precondition(excerpt.contains("Spring") && !excerpt.contains("2026"), excerpt)
    second.rotateLeft()
    precondition(second.recognition == nil && second.imageView.textOverlay == nil)
    key(37)
    key(37)
    precondition(second.recognitionTask == nil && second.recognition == nil)
    print("PASS  OCR, Live Text, selection and full copy, empty result, page cancellation and crop")

    // Force a preview, including a portrait stored in landscape orientation.
    let largeFolder = folder.appendingPathComponent("Large")
    try FileManager.default.createDirectory(at: largeFolder, withIntermediateDirectories: true)
    let large = largeFolder.appendingPathComponent("1.jpg")
    let portrait = largeFolder.appendingPathComponent("2.jpg")
    let invalidated = largeFolder.appendingPathComponent("3.jpg")
    let context = CGContext(data: nil, width: 4500, height: 2880, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(card.cgImage!, in: CGRect(x: 0, y: 0, width: 4500, height: 2880))
    for url in [large, portrait, invalidated] {
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, context.makeImage()!, [kCGImagePropertyOrientation: url == portrait ? 6 : 1] as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
    }
    let native = CGSize(width: 4500, height: 2880)
    // An external open may start decoding before the final window size is known.
    let prepared = ImagePreloadCache.preparing(large, hdr: second.hdrEnabled, limit: 3200)
    waitUntil("early preview") { prepared.isCached(large, mode: second.hdrEnabled ? .hdr : .standard) }
    second.open(large, prepared: prepared)
    loaded(second)
    precondition(second.sourcePixels?.width == 3200)
    second.next()
    loaded(second)
    precondition(second.sourcePixels!.height < 3200 && second.previewOriginalSize?.height == 4500)
    print("PASS  Reuse a larger first preview and size neighbors to the actual window")
    second.open(large)
    loaded(second)
    precondition(second.previewOriginalSize == native && second.sourcePixels!.width < 4500)
    precondition(second.imageView.image!.size == native && second.currentEdit?.source == native)
    let firstPreview = second.sourcePixels!
    second.open(photo)
    loaded(second)
    second.open(large)
    loaded(second)
    precondition(second.sourcePixels === firstPreview)
    let another = manager.newWindow()
    // Automatic resizing can constrain the frame on a short display while
    // retaining the larger preview budget for switching orientations.
    let requested = second.sizing.previewSize(for: second.window)
    another.window.setContentSize(requested)
    precondition(another.sizing.previewSize(for: another.window) == requested)
    another.open(large)
    loaded(another)
    precondition(another.sourcePixels === firstPreview)
    another.rotateRight()
    precondition(second.imageView.image!.size == native && another.imageView.image!.size != native)
    another.window.close()
    print("PASS  Cross-folder and cross-window preview reuse, edits remain local")
    let fitScale = second.imageView.convertToBacking(second.imageView.imageRect).width / native.width
    precondition(close(second.imageView.pixelScale, fitScale))
    let pinchEvent = Gesture()
    pinchEvent.testWindow = second.window
    pinchEvent.point = NSPoint(x: 330, y: 240)
    pinchEvent.kind = .magnify
    pinchEvent.gesturePhase = .began
    second.window.sendEvent(pinchEvent)
    pinchEvent.gesturePhase = .changed
    pinchEvent.amount = 0.09
    let surface = second.imageView.subviews.compactMap { $0 as? NSImageView }.first!
    for _ in 0..<22 {
        second.window.sendEvent(pinchEvent)
        precondition(surface.frame.width < second.imageView.bounds.width * 1.7)
        precondition(surface.frame.height < second.imageView.bounds.height * 1.7)
    }
    precondition(second.imageView.isPinching && second.originalTask != nil)
    pinchEvent.gesturePhase = .ended
    pinchEvent.amount = 0
    second.window.sendEvent(pinchEvent)
    let pinchRect = second.imageView.imageRect
    waitUntil("pinch resolution") { second.originalTask == nil }
    precondition(!second.imageView.isPinching && second.sourcePixels?.width == 4500)
    precondition(second.imageView.imageRect == pinchRect)
    let retainedOriginal = second.sourcePixels
    pinchEvent.gesturePhase = .began
    pinchEvent.amount = -0.15
    second.window.sendEvent(pinchEvent)
    precondition(second.sourcePixels === firstPreview && second.imageView.isPinching)
    pinchEvent.gesturePhase = .ended
    pinchEvent.amount = 0
    second.window.sendEvent(pinchEvent)
    waitUntil("original reused on second pinch") { second.originalTask == nil }
    precondition(second.sourcePixels === retainedOriginal)
    pinchEvent.gesturePhase = .began
    pinchEvent.amount = -0.2
    second.window.sendEvent(pinchEvent)
    second.fit()
    precondition(second.sourcePixels === firstPreview && second.originalTask == nil)
    print("PASS  Bounded surface during pinch, native detail at rest without a viewport jump")
    print("PASS  Reuse existing pixels for reverse pinch, cancel on fit")
    second.actualSize()
    let actualRect = second.imageView.imageRect
    waitUntil("actual pixels") { second.originalTask == nil }
    precondition(second.imageView.imageRect == actualRect && close(second.imageView.pixelScale, 1))
    precondition(second.previewOriginalSize == nil && second.sourcePixels?.width == 4500)
    let canvas = second.imageView
    let drawing = canvas.subviews.compactMap { $0 as? NSImageView }.first!
    let panEvent = Gesture()
    panEvent.testWindow = second.window
    panEvent.point = NSPoint(x: 320, y: 240)
    panEvent.dx = 240
    panEvent.dy = -125
    let previousTile = drawing.image
    canvas.scrollWheel(with: panEvent)
    precondition(canvas.isUpdatingPan && drawing.image === previousTile)
    let panRect = canvas.imageRect
    precondition(close(panRect.minX - actualRect.minX, 240))
    waitUntil("resolve the new pan position") { !canvas.isUpdatingPan }
    precondition(drawing.image !== previousTile && !drawing.isHidden && canvas.imageRect == panRect)
    precondition(drawing.frame.contains(canvas.bounds) && close(canvas.pixelScale, 1))
    panEvent.dx = -250
    panEvent.kind = .leftMouseDragged
    canvas.mouseDragged(with: panEvent)
    precondition(canvas.isUpdatingPan)
    second.fit()
    precondition(!canvas.isUpdatingPan && drawing.frame == canvas.imageRect)
    second.actualSize()
    waitUntil("reload native view after interrupted drag") { second.originalTask == nil }
    precondition(!canvas.isUpdatingPan && canvas.imageRect == actualRect)
    print("PASS  Pan tile reuse, precise detail on settle, cancel pending mouse drag on fit")
    for center in [0.0, 0.55, 1.0] {
        canvas.restoreViewport(ViewportSessionState(zoomMode: .actualSize, magnification: 1,
                                                   centerX: center, centerY: 1 - center))
        let rect = canvas.imageRect
        let visible = rect.intersection(canvas.bounds)
        precondition(drawing.frame.insetBy(dx: -0.5, dy: -0.5).contains(visible))
        precondition(drawing.frame.width < rect.width && drawing.frame.height < rect.height)
        let factor = second.window.backingScaleFactor
        let tile = drawing.image!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let offset = CGPoint(x: ((drawing.frame.minX - rect.minX) * factor).rounded(),
                             y: ((drawing.frame.minY - rect.minY) * factor).rounded())
        let expected = second.sourcePixels!.cropping(to: CGRect(origin: offset,
                              size: CGSize(width: tile.width, height: tile.height)))!
        func samples(_ image: CGImage) -> Data {
            let bitmap = CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 512,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 96))
            return Data(bytes: bitmap.data!, count: 512 * 96)
        }
        precondition(samples(expected) == samples(tile))
    }
    second.fit()
    precondition(second.sourcePixels === firstPreview && second.fittedPreview == nil)
    precondition(second.imageView.image?.size == native && drawing.frame == canvas.imageRect)
    second.actualSize()
    waitUntil("repeat 1:1") { second.originalTask == nil }
    precondition(second.sourcePixels?.width == 4500 && second.imageView.isActualSize)
    print("PASS  Visible region at native scale, pan to both edges and release full-size pixels on fit")
    panEvent.kind = .scrollWheel
    canvas.scrollWheel(with: panEvent)
    precondition(canvas.isUpdatingPan)
    second.next()
    loaded(second)
    precondition(!canvas.isUpdatingPan && !drawing.isHidden)
    print("PASS  Paging cancels a pending pan without leaking the previous photo")
    let upright = CGSize(width: 2880, height: 4500)
    precondition(second.previewOriginalSize == upright && second.imageView.image!.size == upright)
    second.rotateLeft()
    precondition(second.currentEdit?.size == native)
    second.imageView.setZoom(2.0, at: NSPoint(x: 260, y: 320))
    let zoomedRect = second.imageView.imageRect
    waitUntil("zoom detail") { second.originalTask == nil }
    precondition(second.previewOriginalSize == nil && second.sourcePixels?.height == 4500)
    precondition(second.imageView.imageRect == zoomedRect && second.imageView.image?.size == native)
    second.previous()
    loaded(second)
    second.startCrop()
    waitUntil("crop requires full resolution") { second.cropView != nil }
    precondition(second.sourcePixels?.width == 4500 && second.previewOriginalSize == nil)
    second.applyCrop()
    let selection = second.currentEdit!.size
    second.next()
    loaded(second)
    second.previous()
    loaded(second)
    precondition(second.imageView.image?.size == selection)
    second.actualSize()
    waitUntil("restore precise crop") { second.originalTask == nil }
    let export = second.imageView.image!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    precondition(CGSize(width: export.width, height: export.height) == selection)
    second.resetEdits()
    second.next()
    loaded(second)
    second.toggleTextRecognition()
    second.previous()
    loaded(second)
    precondition(second.recognition == nil && second.originalTask == nil && second.pendingAction == nil)
    second.toggleTextRecognition()
    waitUntil("large text recognition", seconds: 45) { second.recognition != nil && second.recognitionTask == nil }
    precondition(second.sourcePixels?.width == 4500 && second.recognition!.panel.textView.string.contains("Spring"))
    second.dismissRecognition()
    precondition(second.fittedPreview == nil && second.previewOriginalSize == native)
    second.go(to: 2)
    loaded(second)
    precondition(second.previewOriginalSize != nil)
    // Replacing a file can preserve both its size and its modification time.
    let attrs = try FileManager.default.attributesOfItem(atPath: invalidated.path)
    let replacedSize = (attrs[.size] as! NSNumber).intValue
    try Data(repeating: 0, count: replacedSize).write(to: invalidated, options: .atomic)
    try FileManager.default.setAttributes([.modificationDate: attrs[.modificationDate]!], ofItemAtPath: invalidated.path)
    second.startCrop()
    waitUntil("replaced source") { second.originalTask == nil }
    precondition(second.cropView == nil && second.status.stringValue.contains("失败"))
    second.open(invalidated)
    waitUntil("recent preview invalidated on replacement") { !second.isLoading }
    precondition(second.sourcePixels == nil && second.imageView.image == nil)
    print("PASS  Large-image preview, EXIF, zoom/1:1, crop, OCR, cancellation and file revision")

    // Exercise the deferred RAW path without shipping camera files in the repo.
    second.open(large)
    loaded(second)
    let preview = second.sourcePixels!
    precondition(ViewerImage(cgImage: preview, isCameraPreview: true).isPreview)
    second.scheduleRAWDevelopment()
    second.imageView.actualSize()
    precondition(second.rawSettleTask != nil && second.originalTask == nil)
    second.next()
    loaded(second)
    let nextPhoto = second.sourcePixels
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    precondition(second.rawSettleTask == nil && !second.isCameraPreview && second.sourcePixels === nextPhoto)
    second.scheduleRAWDevelopment()
    second.startCrop()
    precondition(second.rawSettleTask == nil && second.originalTask != nil && second.cropView == nil)
    waitUntil("develop before crop") { second.cropView != nil }
    precondition(!second.isCameraPreview && second.sourcePixels?.height == 4500 && second.fittedPreview == nil)
    second.cancelCrop()
    print("PASS  RAW preview cancellation, automatic 1:1 deferral and immediate full-resolution crop")

    // Optional integration run with local, supported RAWs that contain camera previews.
    if let path = ProcessInfo.processInfo.environment["KANTU_RAW_FIXTURES"] {
        let files = try ImageListing.files(at: URL(fileURLWithPath: path, isDirectory: true)).files
        precondition(files.count >= 2)
        second.open(files[0])
        loaded(second)
        for i in [0, 1, 0, 1] {
            second.go(to: i)
            loaded(second)
            precondition(second.isCameraPreview && second.rawSettleTask != nil)
            precondition(second.previewOriginalSize == second.imageView.image?.size)
            precondition(second.pipeline.displayedVersion == ImagePreloadCache.FileVersion(files[i]))
        }
        second.rotateRight()
        let rotatedSize = second.imageView.image!.size
        waitUntil("idle RAW development", seconds: 15) { !second.isCameraPreview }
        precondition(second.previewOriginalSize == nil && second.imageView.image?.size == rotatedSize)
        precondition(second.currentEdit?.turn == 1 && second.fittedPreview == nil)
        second.previous()
        loaded(second)
        second.actualSize()
        precondition(second.rawSettleTask == nil && second.originalTask != nil)
        waitUntil("manual RAW 1:1", seconds: 15) { !second.isCameraPreview }
        precondition(second.imageView.isActualSize && second.previewOriginalSize == nil)
        second.fit()
        precondition(second.sourcePixels?.width == Int(second.imageView.image!.size.width))
        print("PASS  Camera RAW navigation, file versions, rotation, idle and manual development")
    }

    // A replacement at the same path can have the same dimensions as the edited photo.
    let revisionURL = folder.appendingPathComponent("revision.tiff")
    try data.write(to: revisionURL)
    second.open(revisionURL)
    loaded(second)
    second.rotateRight()
    var croppedRevision = second.currentEdit!
    croppedRevision.crop(CGRect(x: 5, y: 7, width: 40, height: 24))
    second.displayEdit(croppedRevision)
    second.open(revisionURL)
    loaded(second)
    precondition(second.currentEdit == croppedRevision && second.imageView.image?.size == croppedRevision.size)
    let replacement = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    replacement.bitmapData![0] = 255
    let replacementBytes = replacement.tiffRepresentation!
    precondition(replacementBytes.count != data.count)
    try replacementBytes.write(to: revisionURL, options: .atomic)
    second.open(revisionURL)
    loaded(second)
    precondition(second.currentEdit?.source == croppedRevision.source && second.currentEdit?.changed == false)
    precondition(second.edits[revisionURL] == nil && second.imageView.image?.size == croppedRevision.source)
    second.toggleInfo()
    waitUntil("metadata for replaced file") { second.inspector.metadata != nil }
    precondition(second.inspector.metadata?.fileBytes == Int64(replacementBytes.count))
    second.toggleInfo()
    print("PASS  Reopening preserves edits only for the same revision, even at identical dimensions")

    let animations = folder.appendingPathComponent("GIF")
    try FileManager.default.createDirectory(at: animations, withIntermediateDirectories: true)
    let infinite = animations.appendingPathComponent("1.GIF")
    writeGIF(infinite, delays: [0.08, 0.17, 0.11], repeats: 0)
    writeGIF(animations.appendingPathComponent("2.gif"), delays: [0.05], repeats: nil)
    writeGIF(animations.appendingPathComponent("3.gif"), delays: [0.07, 0.09, 0.1], repeats: 2)
    writeGIF(animations.appendingPathComponent("4.gif"), delays: [0.04, 0.05, 0.06], repeats: nil)
    try data.write(to: animations.appendingPathComponent("5.tiff"))
    second.open(infinite)
    loaded(second)
    waitUntil("GIF first cycle") { second.gif?.index == 1 }
    precondition(second.gif?.decoder.firstDelay == 80_000_000 && second.gif?.delay == 170_000_000)
    precondition(!second.normalBars[7].isHidden && second.gif?.decoder.loopCount == 0)
    func frameColor() -> NSColor {
        let frame = second.imageView.image!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        return NSBitmapImageRep(cgImage: frame).colorAt(x: 1, y: 1)!.usingColorSpace(.deviceRGB)!
    }
    precondition(frameColor().greenComponent > 0.95)
    second.imageView.setZoom(2)
    let zoomed = second.imageView.imageRect
    waitUntil("GIF wrap") { (second.gif?.cycle ?? 0) > 1 && second.gif?.index == 0 }
    precondition(second.imageView.imageRect == zoomed && frameColor().redComponent > 0.95)
    key(35)
    let paused = second.imageView.image
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    precondition(second.gif?.paused == true && second.imageView.image === paused && second.gifTask == nil)
    second.gifButton.performClick(nil)
    waitUntil("GIF continue") { second.gif?.index == 2 }
    precondition(frameColor().blueComponent > 0.95)
    second.rotateRight()
    let rotated = second.imageView.image!
    waitUntil("rotated animation") { second.imageView.image !== rotated }
    precondition(second.imageView.image!.size == NSSize(width: 96, height: 144))
    second.startCrop()
    precondition(second.gifTask == nil)
    second.applyCrop()
    let cropped = second.imageView.image!
    waitUntil("cropped animation") { second.imageView.image !== cropped }
    precondition(second.imageView.image!.size == cropped.size && cropped.size != rotated.size)
    key(37)
    precondition(second.gifTask == nil && second.recognition != nil)
    key(53)
    precondition(second.gifTask != nil)
    second.next()
    loaded(second)
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    precondition(second.gif == nil && second.gifTask == nil && second.normalBars[7].isHidden && frameColor().redComponent > 0.95)
    second.next()
    loaded(second)
    waitUntil("finite GIF") { second.gif?.finished == true }
    precondition(second.gif?.cycle == 2 && second.gif?.index == 2 && frameColor().blueComponent > 0.95)
    key(35)
    waitUntil("GIF replay") { second.gif?.cycle == 1 && second.gif?.finished == false }
    second.next()
    loaded(second)
    waitUntil("GIF without loop extension") { second.gif?.finished == true }
    precondition(second.gif?.cycle == 1)
    second.go(to: 0)
    loaded(second)
    waitUntil("GIF before paging") { second.gif != nil }
    key(124)
    second.go(to: 4)
    loaded(second)
    let still = second.imageView.image
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    precondition(second.gif == nil && second.gifTask == nil && second.imageView.image === still)
    precondition(second.controlsHidden && second.normalBars.allSatisfy(\.isHidden))
    second.go(to: 0)
    loaded(second)
    waitUntil("GIF before window close") { second.gif != nil }
    second.window.close()
    precondition(second.gif == nil && second.gifTask == nil)
    print("PASS  GIF frame timing, loops, replay, pause, zoom, edits, OCR, single frame, paging and close")

    for c in restored.windows { c.window.close() }
    for c in manager.windows { c.window.close() }
    precondition(restored.windows.isEmpty && manager.windows.isEmpty)
    app.delegate = nil
    try testLanguageChoice(in: folder)
}

try MainActor.assumeIsolated { try testViewer() }
