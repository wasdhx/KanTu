import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageListing {
    private static let supported = Set(CGImageSourceCopyTypeIdentifiers() as! [String])

    static func supports(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else {
            return false
        }
        return supported.contains(type.identifier) || type.supertypes.contains { supported.contains($0.identifier) }
    }

    static func files(at url: URL) throws -> (folder: URL, files: [URL], file: String?) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let folder = isDirectory.boolValue ? url : url.deletingLastPathComponent()
        let selected = isDirectory.boolValue ? nil : url.lastPathComponent
        let contents = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        // Enumeration can resolve a parent alias (e.g. /var to /private/var).
        // Keep the caller's path so the early decode and later pages share keys.
        let resolvedParent = contents.first?.deletingLastPathComponent().path != folder.path
        // Check each extension once and avoid re-parsing URLs for every sort comparison.
        var support: [String: Bool] = [:]
        var entries: [(name: String, url: URL)] = []
        entries.reserveCapacity(contents.count)
        for item in contents {
            let ext = item.pathExtension
            let accepted = support[ext] ?? supports(item)
            support[ext] = accepted
            guard accepted, (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            let name = item.lastPathComponent
            entries.append((name, resolvedParent ? folder.appendingPathComponent(name, isDirectory: false) : item))
        }
        if let selected, !entries.contains(where: { $0.name == selected }) {
            guard supports(url) else { throw CocoaError(.fileReadUnknown) }
            entries.append((selected, url))
        }
        entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (folder, entries.map(\.url), selected)
    }
}

@MainActor
final class ViewerController: NSObject, NSWindowDelegate {
    unowned let owner: AppDelegate
    var language: AppLanguage { owner.language }
    var toolbarLabels: [(AppLanguage) -> Void] = []
    private var placeholder: KeyPath<AppLanguage, String> = \.welcome {
        didSet { imageView.placeholder = language[keyPath: placeholder] }
    }
    var statusMessage: KeyPath<AppLanguage, String>? {
        didSet {
            if let statusMessage { status.stringValue = language[keyPath: statusMessage] }
        }
    }
    let window = ViewerWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
    let imageView = ImageView(frame: .zero)
    let sidebar = ThumbnailSidebar(frame: .zero)
    let pipeline = ImagePipeline()
    let status = NSTextField(labelWithString: "")
    let gestures = NSTextField(labelWithString: "")
    let rangePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    var favoriteButton: NSButton!
    var actualButton: NSButton!
    var sidebarButton: NSButton!
    var sidebarArrow: NSButton!
    var sidebarHandle = NSView()
    var actionItems: [NSButton] = []
    var normalBars:[NSView] = []
    var cropBars:[NSView] = []
    var editButtons:[NSButton] = []
    var infoPanel = NSView()
    let inspector = PhotoInspector()
    var compactOpen = NSView()
    let sizing = PhotoWindowSizing()
    var switchingFullscreen = false
    var recognition: (panel: TextRecognitionPanel, surface: NSView)?
    var recognitionTask: Task<Void, Never>?
    let cropLabel = NSTextField(labelWithString:"")
    let ratios = CropRatioPicker()
    var cropApplied = false
    var confirmationTask: Task<Void,Never>?
    var applyButton: NSButton!
    var cropView: CropSelection?
    var viewportBeforeCrop: ViewportSessionState?
    var gif: GIFPlayback?
    var gifTask: Task<Void, Never>?
    var gifButton: NSButton!
    var sourcePixels: CGImage?
    var previewOriginalSize: CGSize?
    var isCameraPreview = false
    var rawSettleTask: Task<Void, Never>?
    var originalTask: Task<Void, Never>?
    var fittedPreview: ViewerImage?
    var releaseOriginalTask: Task<Void, Never>?
    var pendingAction: OriginalAction?
    var edits: [URL:PhotoEdit] = [:]
    let spaceTap = FavoriteShortcut()
    var controlsHidden = false
    var manualImmersion = false
    var hideTask: Task<Void,Never>?
    var previousButton: NSButton!
    var nextButton: NSButton!
    var zoomButtons: [NSButton] = []
    private(set) var range: DisplayRange
    private(set) var files: [URL] = []
    private(set) var index = 0
    private(set) var isLoading = false
    var isHDR = false
    private(set) var favoritesMode = false
    private(set) var sidebarVisible: Bool
    private var collection = ""
    private var movingBackward = false
    private var listingTask: Task<Void, Never>?
    private var loadingIndicatorTask: Task<Void, Never>?
    private var pendingImagePath: String?
    private var pendingViewport: ViewportSessionState?
    private var lastNormalFrame: NSRect?
    private static let favoritesCollection = "favorites"

    var currentURL: URL? { files.indices.contains(index) ? files[index] : nil }
    var isEmpty: Bool { files.isEmpty && !isLoading }
    var hdrEnabled: Bool { range != .standard && DisplayRange.supported }

    init(owner: AppDelegate, state: SessionWindowState?) {
        self.owner = owner
        let preferred = owner.defaults.string(forKey: "viewerDisplayRange").flatMap(DisplayRange.init)
        range = DisplayRange.supported ? (state?.range ?? preferred ?? .high) : .standard
        sidebarVisible = state?.sidebarVisible ?? !owner.defaults.bool(forKey: "viewerSidebarHidden")
        super.init()
        window.delegate = self
        window.manualResizeEnded = { [weak self] in self?.rememberResize() }
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        imageView.directions = owner.directions
        buildInterface()
        applyLanguage()
        window.keyboardNavigationHandler = { [weak self] event in self?.handleKey(event) ?? false }
        imageView.onPage = { [weak self] step in self?.navigate(step, beepAtEdge: false) }
        imageView.onOpen = { [weak self] url in self?.open(url) }
        imageView.onZoom = { [weak self] _ in
            self?.updateZoomLabel()
            self?.checkDisplayResolution()
        }
        sidebar.onSelect = { [weak self] row in self?.go(to: row) }
        sidebar.onVisibleRowsChange = { [weak self] in self?.refreshPreload() }
    }

    // Relabel views in place. Reopening a photo would discard its viewport,
    // crop selection, GIF frame and any text selected in the OCR panel.
    func applyLanguage() {
        let title = favoritesMode ? language.favorites : language.appName
        window.title = currentURL.map { $0.lastPathComponent + " — " + title } ?? title
        imageView.placeholder = language[keyPath: placeholder]
        if let statusMessage { status.stringValue = language[keyPath: statusMessage] }
        else if currentURL != nil { updateStatus() }
        else if placeholder == \.welcome { status.stringValue = language.appName }

        toolbarLabels.forEach { $0(language) }
        rangePicker.removeAllItems()
        rangePicker.addItems(withTitles: DisplayRange.allCases.map { $0.title(in: language) })
        rangePicker.toolTip = language.dynamicRange
        rangePicker.setAccessibilityLabel(language.dynamicRange)
        configureRange()
        sidebar.applyLanguage(language)
        inspector.applyLanguage(language)
        recognition?.panel.applyLanguage(language)
        ratios.applyLanguage(language)
        if let cropView { updateCropLabel(cropView.selection) }
        if cropApplied { applyButton.title = language.applied }
        updateSidebarButtons()
        updateGIFButton()
        updateZoomLabel()
        updateButtons()
    }

    func captureSessionState() -> SessionWindowState? {
        guard let path = currentURL?.path ?? pendingImagePath else { return nil }
        // Temporary edit coordinates are local to this window. Restore an
        // unedited file at fit rather than applying a cropped viewport to it.
        let savedViewport = currentEdit?.changed == true ? nil : viewportBeforeCrop ?? imageView.captureViewport()
        let frame = lastNormalFrame ?? window.frame
        return SessionWindowState(
            frame: SessionRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
            imagePath: path, viewport: isLoading ? pendingViewport : savedViewport,
            isMiniaturized: window.isMiniaturized, favoritesMode: favoritesMode,
            sidebarVisible: sidebarVisible, range: range)
    }

    func restoreSession(_ state: SessionWindowState) {
        guard let path = state.imagePath else { return }
        if state.favoritesMode { loadFavorites(restoring: state) }
        else { open(URL(fileURLWithPath: path), restoring: state) }
    }

    private func rememberResize() {
        guard !switchingFullscreen, !window.styleMask.contains(.fullScreen) else { return }
        sizing.rememberManualFrame(window.frame)
    }

    func windowDidEndLiveResize(_ notification: Notification) { rememberResize() }

    func windowWillEnterFullScreen(_ notification: Notification) {
        lastNormalFrame = window.frame
        switchingFullscreen = true
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        lastNormalFrame = nil
        switchingFullscreen = false
        followCurrentPhoto()
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        lastNormalFrame = nil
        switchingFullscreen = false
    }
    func windowDidMiniaturize(_ notification: Notification) { updateGIFPlayback() }
    func windowDidDeminiaturize(_ notification: Notification) { updateGIFPlayback(); followCurrentPhoto() }
    func windowDidChangeScreen(_ notification: Notification) { updateZoomLabel() }
    func windowWillClose(_ notification: Notification) {
        inspector.clear()
        spaceTap.cancel()
        cancelOriginal()
        stopGIF()
        dismissRecognition()
        listingTask?.cancel()
        loadingIndicatorTask?.cancel()
        pipeline.cancel()
        hideTask?.cancel()
        confirmationTask?.cancel()
        sidebar.cancel()
        owner.didClose(self)
        sourcePixels = nil
        imageView.image = nil
    }

    @objc func openFolder() { chooseFile(directory: true) }
    @objc func openFile() { chooseFile(directory: false) }
    private func chooseFile(directory: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        if !directory { panel.allowedContentTypes = [.image] }
        panel.prompt = directory ? language.openFolder : language.openImage
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.open(url) }
        }
    }

    private func startListing(favorites: Bool, restoring: SessionWindowState?, prepared: ImagePreloadCache? = nil) {
        inspector.clear()
        spaceTap.cancel()
        cancelOriginal()
        stopGIF()
        dismissRecognition()
        clearConfirmation()
        cancelCrop()
        infoPanel.isHidden = true
        wakeControls()
        sourcePixels = nil
        listingTask?.cancel()
        loadingIndicatorTask?.cancel()
        pipeline.cancel(replacingWith: prepared)
        isLoading = true
        favoritesMode = favorites
        files = []
        index = 0
        pendingViewport = restoring?.viewport
        pendingImagePath = restoring?.imagePath
        placeholder = \.loadingList
        imageView.image = nil
        sidebar.reload(files: [], selected: -1, favorites: [])
        window.title = favorites ? language.favorites : language.appName
        statusMessage = placeholder
        status.toolTip = nil
        updateButtons()
    }

    private var previewPixels: CGSize {
        let size = sizing.previewSize(for: window)
        return imageView.convertToBacking(NSRect(origin: .zero, size: size)).size
    }

    func open(_ url: URL, restoring state: SessionWindowState? = nil, prepared: ImagePreloadCache? = nil) {
        let cache = prepared ?? ImagePreloadCache.preparing(url, hdr: hdrEnabled,
            limit: ImagePipeline.previewLimit(for: previewPixels))
        startListing(favorites: false, restoring: state, prepared: cache)
        listingTask = Task { [weak self] in
            do {
                let listing = try await Task.detached(priority: .userInitiated) {
                    var target = url
                    if state != nil && !FileManager.default.fileExists(atPath: url.path) {
                        target = url.deletingLastPathComponent()
                    }
                    return try ImageListing.files(at: target)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.collection = listing.folder.standardizedFileURL.path
                let remembered = self.owner.positions[self.collection].map { URL(fileURLWithPath: $0).lastPathComponent }
                let target = listing.file ?? remembered
                let position = listing.files.firstIndex { $0.lastPathComponent == target } ?? 0
                self.setListing(listing.files, position: position, restoring: state)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.pipeline.cancel()
                self.showEmpty(\.folderFailed)
                self.statusMessage = nil
                self.status.stringValue = url.path
            }
        }
    }

    private func showEmpty(_ text: KeyPath<AppLanguage, String>) {
        inspector.clear()
        spaceTap.cancel()
        cancelOriginal()
        stopGIF()
        dismissRecognition()
        loadingIndicatorTask?.cancel()
        isLoading = false
        pendingViewport = nil
        pendingImagePath = nil
        placeholder = text
        imageView.image = nil
        statusMessage = text
        sourcePixels = nil
        wakeControls()
        updateButtons()
    }

    @objc func showFavorites() {
        guard !owner.favorites.isEmpty else {
            let alert = NSAlert()
            alert.messageText = language.noFavorites
            alert.informativeText = language.favoritesHint
            alert.addButton(withTitle: language.ok)
            alert.beginSheetModal(for: window)
            return
        }
        loadFavorites(restoring: nil)
    }

    private func loadFavorites(restoring state: SessionWindowState?) {
        startListing(favorites: true, restoring: state)
        collection = Self.favoritesCollection
        let favorites = owner.favorites
        listingTask = Task { [weak self] in
            let available = await Task.detached(priority: .userInitiated) {
                favorites.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
            }.value
            guard !Task.isCancelled, let self else { return }
            let target = state?.imagePath ?? self.owner.positions[self.collection]
            let position = available.firstIndex { $0.standardizedFileURL.path == target } ?? 0
            self.setListing(available, position: position, restoring: state)
        }
    }

    func favoritesDidChange() {
        if favoritesMode { cancelCrop() }
        guard favoritesMode else {
            updateButtons()
            sidebar.updateFavorites(Set(owner.favorites))
            return
        }
        if files.isEmpty && isLoading { loadFavorites(restoring: nil); return }
        let current = currentURL
        let knownPaths = Set(files.map { $0.standardizedFileURL.path })
        files = owner.favorites.compactMap { path in
            guard knownPaths.contains(path) || FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        index = current.flatMap { files.firstIndex(of: $0) } ?? max(0, min(index, files.count - 1))
        reloadSidebar()
        if currentURL == nil {
            pipeline.cancel()
            window.title = language.favorites
            showEmpty(\.emptyFavorites)
        } else if current != currentURL {
            showImage()
        } else {
            refreshPreload()
            updateButtons()
            updateStatus()
        }
    }

    @objc func toggleFavorite() {
        guard let url = currentURL else { return }
        owner.toggleFavorite(url)
    }

    private func setListing(_ items: [URL], position: Int, restoring state: SessionWindowState?) {
        files = items
        index = position
        movingBackward = false
        reloadSidebar()
        guard let url = currentURL else {
            showEmpty(favoritesMode ? \.missingFavorites : \.emptyFolder)
            return
        }
        scheduleHide()
        showImage(viewport: state?.imagePath == url.path ? state?.viewport : nil, remember: state == nil)
    }

    private func reloadSidebar() {
        if sidebarVisible {
            sidebar.reload(files: files, selected: index, favorites: Set(owner.favorites), edits: edits)
        } else {
            sidebar.reload(files: [], selected: -1, favorites: [])
        }
    }

    private var preloadNeighbors: [URL] {
        ImagePipeline.neighbors(in: files, at: index, movingBackward: movingBackward,
                                visibleRows: sidebarVisible ? sidebar.visibleRows : nil)
    }

    private func refreshPreload() {
        guard currentURL != nil else { return }
        pipeline.updateNeighbors(preloadNeighbors)
    }

    func showImage(viewport: ViewportSessionState? = nil, remember: Bool = true) {
        sizing.beginPhoto()
        inspector.clear()
        spaceTap.cancel()
        cancelOriginal()
        stopGIF()
        dismissRecognition()
        guard let url = currentURL else { return }
        clearConfirmation()
        sourcePixels = nil
        pendingImagePath = nil
        pendingViewport = viewport
        isLoading = true
        isHDR = false
        // Like SimpView's ImageDocument, avoid flashing a loading indicator
        // on cache hits. The existing frame stays until the next one is ready.
        loadingIndicatorTask?.cancel()
        if imageView.image == nil {
            placeholder = \.loadingImage
        } else {
            loadingIndicatorTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self, self.isLoading else { return }
                self.placeholder = \.loadingImage
                self.imageView.image = nil
            }
        }
        window.title = url.lastPathComponent + " — " + (favoritesMode ? language.favorites : language.appName)
        if sidebarVisible { sidebar.select(index) }
        updateButtons()
        updateStatus()
        if remember { owner.remember(url, in: collection) }
        let pixels = previewPixels
        pipeline.load(url, neighbors: preloadNeighbors, hdr: hdrEnabled, displayPixels: pixels) { [weak self] result in
            guard let self, self.currentURL == url else { return }
            self.loadingIndicatorTask?.cancel()
            self.isLoading = false
            if let result {
                // A different photo can replace an edited file without changing its dimensions.
                if let saved = self.edits[url], saved.version != self.pipeline.displayedVersion {
                    self.edits[url] = nil
                    self.sidebar.updateEdit(nil, for: url, invalidateThumbnail: true)
                }
                let cg = result.cgImage
                self.isHDR = result.isHDR
                self.sourcePixels = cg
                // An existing edit on this exact file already has the developed RAW size.
                let originalSize = result.isCameraPreview ? self.edits[url]?.source ?? result.originalSize
                                                         : result.originalSize
                self.previewOriginalSize = result.isPreview ? originalSize : nil
                if result.isCameraPreview { self.scheduleRAWDevelopment() }
                if let edit = self.currentEdit { self.displayEdit(edit) }
                if let viewport { self.imageView.restoreViewport(viewport) }
                else if self.owner.directions.openAtNativeSize { self.imageView.actualSize(cover: self.owner.directions.fillGaps) }
                self.startGIFIfNeeded(url)
            } else {
                self.imageView.image = nil
                self.placeholder = \.damagedImage
            }
            self.pendingViewport = nil
            self.updateStatus()
            self.updateButtons()
            self.updateZoomLabel()
        }
    }

    func go(to row: Int) {
        guard cropView == nil, files.indices.contains(row), row != index else { return }
        movingBackward = row < index
        index = row
        showImage()
    }

    func navigate(_ step: Int, beepAtEdge: Bool = true) {
        guard !files.isEmpty else { return }
        let nextIndex = index + step
        guard files.indices.contains(nextIndex) else {
            if beepAtEdge { NSSound.beep() }
            return
        }
        go(to: nextIndex)
    }

    @objc func previous() { navigate(-1) }
    @objc func next() { navigate(1) }
    @objc func zoomIn() { guard cropView == nil else { return }; imageView.setZoom(imageView.zoom * 1.25) }
    @objc func zoomOut() { guard cropView == nil else { return }; imageView.setZoom(imageView.zoom / 1.25) }
    @objc func fit() { guard cropView == nil else { return }; imageView.fit() }
    @objc func actualSize() {
        guard cropView == nil else { return }
        imageView.actualSize()
        if isCameraPreview { loadOriginal() }
    }
    @objc func newWindow() { owner.newWindow() }
    @objc func showSettings() { owner.showSettings(in: window) }

    @objc func toggleSidebar() {
        guard cropView == nil, !files.isEmpty else { return }
        if recognition != nil {
            dismissRecognition()
            if sidebarVisible { return }
        }
        if manualImmersion {
            manualImmersion = false
            sidebarVisible = true
        } else {
            sidebarVisible.toggle()
        }
        owner.defaults.set(!sidebarVisible, forKey: "viewerSidebarHidden")
        updateSidebarButtons()
        if !sidebarVisible {
            hideControls()
        } else if controlsHidden {
            refreshControls()
        } else {
            wakeControls()
        }
        window.contentView?.layoutSubtreeIfNeeded()
        reloadSidebar()
        refreshPreload()
    }

    @objc func changeRange() {
        guard DisplayRange.supported, DisplayRange.allCases.indices.contains(rangePicker.indexOfSelectedItem) else { return }
        cancelCrop()
        let oldHDR = hdrEnabled
        range = DisplayRange.allCases[rangePicker.indexOfSelectedItem]
        owner.defaults.set(range.rawValue, forKey: "viewerDisplayRange")
        configureRange()
        if hdrEnabled != oldHDR {
            showImage(viewport: isLoading ? pendingViewport : imageView.captureViewport(), remember: false)
        }
    }

    private func configureRange() {
        rangePicker.selectItem(at: DisplayRange.allCases.firstIndex(of: range)!)
        rangePicker.isEnabled = DisplayRange.supported
        imageView.hdrEnabled = hdrEnabled
        imageView.constrainedHDR = range == .constrainedHigh
    }
}
