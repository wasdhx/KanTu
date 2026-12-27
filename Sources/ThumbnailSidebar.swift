import AppKit
import ImageIO

private final class ThumbnailTable: NSTableView {
    // Leave arrow-key navigation with the viewer after a thumbnail click.
    override var acceptsFirstResponder: Bool { false }

    // Rows drawn inside the centering insets are interactive too. Resolve the
    // clicked row before AppKit can autoscroll it under the pointer.
    override func mouseDown(with event: NSEvent) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index >= 0 else { return }
        selectRowIndexes([index], byExtendingSelection: false)
    }
}

// Move by whole rows so even a slow trackpad stroke keeps the selection centered.
private final class ThumbnailScrollView: NSScrollView {
    var onStep: ((Int) -> Void)?
    private var distance: CGFloat = 0
    private var lastTime: TimeInterval = 0

    override func hitTest(_ point: NSPoint) -> NSView? {
        // AppKit puts a background view over the inset regions. Keep the
        // scrollbar interactive and route clicks on visible rows to the table.
        guard let hit = super.hitTest(point) else { return nil }
        if let scroller = verticalScroller, hit.isDescendant(of: scroller) { return hit }
        if let table = documentView as? ThumbnailTable,
           table.row(at: table.convert(point, from: superview)) >= 0 { return table }
        return hit
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase.contains(.began) || event.phase.contains(.cancelled) ||
            event.timestamp - lastTime > 0.25 { distance = 0 }
        lastTime = event.timestamp
        let dy = event.scrollingDeltaY
        guard dy != 0, abs(dy) >= abs(event.scrollingDeltaX) else { return }
        if event.hasPreciseScrollingDeltas {
            distance -= dy
            let rows = Int((distance / verticalLineScroll).rounded())
            guard rows != 0 else { return }
            distance -= CGFloat(rows) * verticalLineScroll
            onStep?(rows)
        } else {
            onStep?(dy < 0 ? 1 : -1)
        }
    }
}

private final class ThumbnailRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override var isSelected: Bool {
        didSet {
            // Both rows may already be on screen when the selection moves.
            if oldValue != isSelected {
                for cell in subviews where cell is ThumbnailCell { cell.needsLayout = true }
            }
        }
    }

    // The image size and shadow indicate selection. Keep native table selection
    // for navigation and accessibility without drawing the system highlight.
    override func drawSelection(in dirtyRect: NSRect) {}
}

private enum ThumbnailLayout {
    static func photo(in row: NSRect, selected: Bool) -> NSRect {
        selected ? row.insetBy(dx: 4, dy: 2.4) : row.insetBy(dx: 15, dy: 9)
    }
}

private final class ThumbnailCell: NSTableCellView {
    let photo = NSImageView()
    let clip = NSView()
    let star = NSImageView()
    var request: BlockOperation?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        photo.imageAlignment = .alignCenter
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.layer?.cornerRadius = 10
        clip.addSubview(photo)
        star.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)
        star.contentTintColor = .systemPink
        addSubview(clip)
        addSubview(star)
        imageView = photo
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let selected = (superview as? NSTableRowView)?.isSelected == true
        clip.frame = ThumbnailLayout.photo(in: bounds, selected: selected)
        clip.alphaValue = selected ? 1 : 0.60
        let b = clip.bounds
        if let size = photo.image?.size, size.width > 0 && size.height > 0 {
            let k = max(b.width/size.width,b.height/size.height)
            photo.frame = NSRect(x:(b.width-size.width*k)/2,y:(b.height-size.height*k)/2,
                                 width:size.width*k,height:size.height*k)
        }
        star.frame = NSRect(x: clip.frame.maxX - 20, y: clip.frame.maxY - 20, width: 15, height: 15)
    }

    func markFavorite(_ favorite: Bool) {
        star.isHidden = !favorite
        needsLayout = true
    }

    func display(_ thumbnail: NSImage?, edit: PhotoEdit?) {
        var thumbnail = thumbnail
        if let edit, let pixels = thumbnail?.cgImage(forProposedRect:nil,context:nil,hints:nil),
           let result = edit.render(pixels) { thumbnail = NSImage(cgImage:result,size:.zero) }
        needsLayout = true
        photo.imageScaling = thumbnail == nil ? .scaleNone : .scaleProportionallyUpOrDown
        photo.image = thumbnail ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
    }

    func cancel() {
        request?.cancel()
        request = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancel()
        photo.image = nil
    }
}

final class ThumbnailSidebar: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((Int) -> Void)?
    var onVisibleRowsChange: (() -> Void)?
    private(set) var selectedIndex = -1
    private var language = AppLanguage.simplifiedChinese
    private let table = ThumbnailTable()
    private let scroll = ThumbnailScrollView()
    private var files: [URL] = []
    private var favorites = Set<String>()
    private var edits:[URL:PhotoEdit] = [:]
    private var applyingSelection = false
    private var lastVisibleRows: Range<Int>?
    private let cache = NSCache<NSURL, NSImage>()
    // Share the concurrency limit across all open windows.
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "local.codex.imageviewer.thumbnails"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        cache.totalCostLimit = 16 * 1024 * 1024
        cache.countLimit = 100
        let column = NSTableColumn(identifier: .init("thumbnail"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.style = .plain
        table.headerView = nil
        table.allowsEmptySelection = false
        table.rowHeight = 74
        table.intercellSpacing = .zero
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.backgroundColor = .clear
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = 23
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.backgroundColor = NSColor(calibratedRed:0.098,green:0.17,blue:0.25,alpha:0.3).cgColor
        layer?.masksToBounds = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        table.focusRingType = .none
        table.delegate = self
        table.dataSource = self
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.verticalScrollElasticity = .none
        scroll.documentView = table
        scroll.verticalLineScroll = table.rowHeight
        scroll.onStep = { [weak self] step in
            guard let self, self.selectedIndex >= 0 else { return }
            self.onSelect?(min(self.files.count - 1, max(0, self.selectedIndex + step)))
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipMoved),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // The selected row is always centered. Draw behind the table so the row
    // boundary doesn't cut off the soft shadow beneath the photo.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard selectedIndex >= 0 else { return }
        let row = NSRect(x: 0, y: bounds.midY - table.rowHeight / 2, width: bounds.width, height: table.rowHeight)
        let photo = ThumbnailLayout.photo(in: row, selected: true)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.midY)).addClip()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
        shadow.shadowBlurRadius = 4.5
        shadow.shadowOffset = NSSize(width: 0, height: -3.25)
        shadow.set()
        NSColor.black.setFill()
        NSBezierPath(roundedRect: photo.insetBy(dx: 1, dy: 0.5), xRadius: 9.5, yRadius: 9.5).fill()
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds.insetBy(dx: 0, dy: 6)
        let padding = max(0, (scroll.bounds.height - table.rowHeight) / 2)
        if scroll.contentInsets.top != padding {
            scroll.contentInsets = NSEdgeInsets(top: padding, left: 0, bottom: padding, right: 0)
            needsDisplay = true
        }
        centerSelection()
        notifyVisibleRows()
    }

    private func notifyVisibleRows() {
        let rows = visibleRows
        guard rows != lastVisibleRows else { return }
        lastVisibleRows = rows
        onVisibleRowsChange?()
    }

    var visibleRows: Range<Int>? {
        guard selectedIndex >= 0, !scroll.bounds.isEmpty else { return nil }
        // NSTableView rounds the clip to whole points. The scaled strip can
        // have a fractional edge, so include either partially visible row.
        let clip = scroll.contentView.bounds
        guard !clip.isEmpty else { return nil }
        let first = max(0, Int(floor(clip.minY / table.rowHeight)))
        let end = min(files.count, Int(ceil(clip.maxY / table.rowHeight)))
        return first < end ? first..<end : nil
    }

    private func centerSelection() {
        let clip = scroll.contentView
        guard selectedIndex >= 0, !clip.bounds.isEmpty else { return }
        let y = table.rect(ofRow: selectedIndex).midY - clip.bounds.height / 2
        guard abs(clip.bounds.minY - y) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    // A scrollbar drag or accessibility scroll can bypass scrollWheel.
    // Let the current layout or table selection finish before reading the center.
    @objc private func clipMoved() {
        // A scaled clip may settle on a different pixel boundary after layout.
        notifyVisibleRows()
        guard !applyingSelection, selectedIndex >= 0,
              abs(table.rect(ofRow: selectedIndex).midY - scroll.contentView.bounds.midY) > 0.5 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selectedIndex >= 0, !self.scroll.bounds.isEmpty else { return }
            let clip = self.scroll.contentView
            let row = self.table.row(at: NSPoint(x: clip.bounds.midX, y: clip.bounds.midY))
            if self.files.indices.contains(row), row != self.selectedIndex { self.onSelect?(row) }
            self.centerSelection()
        }
    }

    func updateEdit(_ edit:PhotoEdit?, for url:URL, invalidateThumbnail: Bool = false) {
        if invalidateThumbnail { cache.removeObject(forKey: url as NSURL) }
        edits[url] = edit
        if let row = files.firstIndex(of:url) {
            table.reloadData(forRowIndexes:IndexSet(integer:row),columnIndexes:IndexSet(integer:0))
        }
    }

    func reload(files: [URL], selected: Int, favorites: Set<String>, edits:[URL:PhotoEdit] = [:]) {
        self.edits = edits
        cancel()
        self.files = files
        self.favorites = favorites
        applyingSelection = true
        table.reloadData()
        select(selected)
        applyingSelection = false
    }

    func select(_ index: Int) {
        let hadSelection = selectedIndex >= 0
        selectedIndex = files.indices.contains(index) ? index : -1
        if hadSelection != (selectedIndex >= 0) { needsDisplay = true }
        guard selectedIndex >= 0 else { table.deselectAll(nil); return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        centerSelection()
    }

    func applyLanguage(_ language: AppLanguage) {
        self.language = language
        table.setAccessibilityLabel(language.thumbnails)
        table.enumerateAvailableRowViews { row, _ in
            (row.view(atColumn: 0) as? ThumbnailCell)?.star.setAccessibilityLabel(language.favorited)
        }
    }

    func updateFavorites(_ paths: Set<String>) {
        favorites = paths
        table.enumerateAvailableRowViews { rowView, row in
            guard self.files.indices.contains(row) else { return }
            let cell = rowView.view(atColumn: 0) as? ThumbnailCell
            cell?.markFavorite(paths.contains(self.files[row].standardizedFileURL.path))
        }
    }

    func cancel() {
        table.enumerateAvailableRowViews { rowView, _ in
            (rowView.view(atColumn: 0) as? ThumbnailCell)?.cancel()
        }
        cache.removeAllObjects()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard !applyingSelection, files.indices.contains(row), row != selectedIndex else { return }
        selectedIndex = row
        onSelect?(row)
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("thumbnailRow")
        let view = tableView.makeView(withIdentifier: id, owner: self) as? ThumbnailRow ?? ThumbnailRow()
        view.identifier = id
        return view
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        (rowView.view(atColumn: 0) as? ThumbnailCell)?.cancel()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("thumbnailCell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ThumbnailCell ?? ThumbnailCell()
        cell.identifier = id
        let url = files[row]
        cell.setAccessibilityLabel(url.lastPathComponent)
        cell.star.setAccessibilityLabel(language.favorited)
        cell.toolTip = url.path
        cell.markFavorite(favorites.contains(url.standardizedFileURL.path))
        cell.cancel()
        let cached = cache.object(forKey: url as NSURL)
        cell.display(cached,edit:edits[url])
        if cached == nil { requestThumbnail(url, for: cell) }
        return cell
    }

    private func requestThumbnail(_ url: URL, for cell: ThumbnailCell) {
        let job = BlockOperation()
        cell.request = job
        job.addExecutionBlock { [weak self, weak cell, weak job] in
            guard let job, !job.isCancelled else { return }
            let result = autoreleasepool { () -> CGImage? in
                let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
                      !job.isCancelled else { return nil }
                // RAW files typically contain a camera-rendered preview.
                // Forcing development here would compete with the main image.
                let policy = ImageDocument.isCameraRAW(source)
                    ? kCGImageSourceCreateThumbnailFromImageIfAbsent
                    : kCGImageSourceCreateThumbnailFromImageAlways
                let options: [CFString: Any] = [
                    policy: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 320
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }
            guard !job.isCancelled else { return }
            DispatchQueue.main.async {
                // A reused cell can be showing a different folder by the time decoding ends.
                guard let self, let cell, cell.request === job, !job.isCancelled else { return }
                cell.request = nil
                guard let result else { return }
                let image = NSImage(cgImage: result, size: .zero)
                self.cache.setObject(image, forKey: url as NSURL, cost: result.bytesPerRow * result.height)
                cell.display(image,edit:self.edits[url])
            }
        }
        Self.workers.addOperation(job)
    }
}
