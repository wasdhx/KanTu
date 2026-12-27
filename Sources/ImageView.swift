import AppKit
import VisionKit

// One horizontal stroke can turn at most one page, even if it continues
// over the new image. A vertical scroll locks out navigation for that stroke.
private struct PageSwipe {
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var locked = false
    private var lastTime: TimeInterval?

    mutating func step(for event: NSEvent) -> Int? {
        guard event.momentumPhase.isEmpty else { return nil }
        let phase = event.phase
        if phase.contains(.cancelled) || phase.contains(.mayBegin) {
            self = PageSwipe()
            return nil
        }
        // Some devices send precise deltas without gesture phases.
        if phase.contains(.began) || (phase.isEmpty && event.timestamp - (lastTime ?? 0) > 0.22) {
            self = PageSwipe()
        }
        lastTime = event.timestamp
        defer { if phase.contains(.ended) { self = PageSwipe() } }
        guard !locked else { return nil }
        horizontal += event.scrollingDeltaX
        vertical += abs(event.scrollingDeltaY)
        if vertical >= 20 && vertical > abs(horizontal) {
            locked = true
            return nil
        }
        guard abs(horizontal) >= 48, abs(horizontal) > vertical * 1.4 else { return nil }
        locked = true
        // Use finger direction for paging even when natural scrolling is off.
        let fingerDelta = event.isDirectionInvertedFromDevice ? horizontal : -horizontal
        return fingerDelta < 0 ? 1 : -1
    }
}

// NSImageView dynamic range handling and normalized viewport restoration adapted
// from SimpView v2026-12-06.848bd89, ImageViewport.swift (c) J.D. Purcell, MIT.
// The enclosing canvas owns gestures. The child view renders the decoded image
// directly, without flattening HDR into a standard-range drawing context.
final class ImageView: NSView {
    var acceptsImageInput = true
    var onPage: ((Int) -> Void)?
    var directions = GestureDirections() {
        didSet {
            if directions.reversePaging != oldValue.reversePaging { swipe = PageSwipe() }
        }
    }
    var onZoom: ((CGFloat) -> Void)?
    var onOpen: ((URL) -> Void)?
    var placeholder = "" {
        didSet { if image == nil { needsDisplay = true } }
    }

    var hdrEnabled = true { didSet { updateDynamicRange() } }
    var constrainedHDR = false { didSet { updateDynamicRange() } }
    // Keep the complete image for edits and export. Only the visible portion of
    // a zoomed photo needs a display surface.
    private var representedImage: NSImage?
    private var backingPixels: CGImage?
    private var displayedRegion: CGRect?
    private var regionPixelScale: CGFloat = 1
    // Keep the small, already oriented preview under the sharp tile when
    // dragging across its edge. Neither surface needs repainting per event.
    private let panBackdrop = NSView()
    private let margins = NativeMargins(frame: .zero)
    private var panPreview: CGImage?
    private var panTask: Task<Void, Never>?
    var isUpdatingPan: Bool { panTask != nil }
    var image: NSImage? {
        get { representedImage }
        set { setImage(newValue, pixels: nil) }
    }

    func displayPhoto(_ pixels: CGImage, logicalSize: CGSize) {
        setImage(NSImage(cgImage: pixels, size: logicalSize), pixels: pixels)
    }

    private func setImage(_ newValue: NSImage?, pixels: CGImage?) {
        endPan()
        panPreview = nil
        margins.reset(to: pixels)
        representedImage = newValue
        backingPixels = pixels
        displayedRegion = nil
        imageView.image = newValue
        imageView.isHidden = newValue == nil
        needsDisplay = true
        fit()
    }

    func replacePixelsPreservingViewport(_ pixels: CGImage, logicalSize: CGSize? = nil,
                                         prepared: (region: CGRect, tile: CGImage)? = nil,
                                         reusePreviewForPan: Bool = true) {
        endPan()
        if logicalSize != nil { margins.reset(to: pixels) }
        // A camera JPEG may have a different color rendering from developed RAW.
        panPreview = prepared != nil && reusePreviewForPan ? backingPixels : nil
        let size = logicalSize ?? CGSize(width: pixels.width, height: pixels.height)
        representedImage = NSImage(cgImage: pixels, size: size)
        backingPixels = pixels
        displayedRegion = nil
        if let (region, tile) = prepared { installTile(tile, region: region) }
        positionImage()
    }

    private let imageView = NSImageView()
    private(set) var textOverlay: NSView?

    @available(macOS 13, *)
    func installTextOverlay(_ analysis: ImageAnalysis) {
        endPan()
        showEntireImage(in: imageRect)
        let overlay = ImageAnalysisOverlayView(frame: imageView.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.preferredInteractionTypes = .textSelection
        overlay.isSupplementaryInterfaceHidden = true
        imageView.addSubview(overlay)
        overlay.trackingImageView = imageView
        overlay.analysis = analysis
        textOverlay = overlay
    }

    func removeTextOverlay() {
        textOverlay?.removeFromSuperview()
        textOverlay = nil
        positionImage()
    }

    private var zoomMode: ViewportZoomMode = .fit
    private var manualZoom: CGFloat = 1
    private var viewportCenter = NSPoint(x: 0.5, y: 0.5)
    private var swipe = PageSwipe()
    private var pinchFocus: NSPoint?
    private var lastMagnification: TimeInterval = 0
    // A device can omit the final phase if focus changes during a gesture.
    var isPinching: Bool {
        pinchFocus != nil && ProcessInfo.processInfo.systemUptime - lastMagnification < 0.12
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        wantsLayer = true
        layer?.masksToBounds = true
        imageView.imageAlignment = .alignCenter
        // imageRect already has the correct aspect ratio, including at 1:1.
        imageView.imageScaling = .scaleAxesIndependently
        imageView.isEditable = false
        imageView.isHidden = true
        updateDynamicRange()
        panBackdrop.layer = CALayer()
        panBackdrop.wantsLayer = true
        panBackdrop.isHidden = true
        addSubview(margins)
        addSubview(panBackdrop)
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateDynamicRange() {
        if #available(macOS 14.0, *) {
            imageView.preferredImageDynamicRange =
                hdrEnabled ? (constrainedHDR ? .constrainedHigh : .high) : .standard
        }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsImageInput, let hit = super.hitTest(point) else { return nil }
        // Keep panning and double-click zoom outside recognized text.
        if #available(macOS 13, *), let overlay = textOverlay as? ImageAnalysisOverlayView,
           overlay.hasText(at: overlay.convert(point, from: superview)) {
            return hit.isDescendant(of: overlay) ? hit : overlay
        }
        return self
    }

    private var center: NSPoint { NSPoint(x: bounds.midX, y: bounds.midY) }
    // The controller creates each NSImage with its oriented CGImage pixel dimensions.
    private var fitScale: CGFloat {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return 0 }
        return min(bounds.width / size.width, bounds.height / size.height)
    }

    private var fittedPixelScale: CGFloat {
        guard window != nil else { return fitScale }
        return convertToBacking(NSSize(width: fitScale, height: fitScale)).width
    }

    private var actualZoom: CGFloat {
        let scale = fittedPixelScale
        return scale > 0 ? 1 / scale : 1
    }

    // 100% is a lower bound in cover mode. Round neither axis independently.
    private var coverScale: CGFloat {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return 1 }
        let area = window == nil ? bounds.size : convertToBacking(bounds.size)
        return max(1, area.width / size.width, area.height / size.height)
    }

    var isActualSize: Bool { zoomMode == .actualSize || (zoomMode == .nativeCover && coverScale == 1) }
    var zoom: CGFloat {
        switch zoomMode {
        case .fit: return 1
        case .actualSize: return actualZoom
        case .nativeCover: return actualZoom * coverScale
        case .custom: return manualZoom
        }
    }

    /// Displayed backing pixels per source pixel. This differs from the fit-relative zoom.
    var pixelScale: CGFloat { isActualSize ? 1 : fittedPixelScale * zoom }

    private var scaledSize: NSSize {
        guard let size = image?.size else { return .zero }
        if zoomMode == .actualSize || zoomMode == .nativeCover {
            let native = window == nil ? size : convertFromBacking(size)
            let factor = zoomMode == .nativeCover ? coverScale : 1
            return NSSize(width: native.width * factor, height: native.height * factor)
        }
        let scale = fitScale * zoom
        return NSSize(width: size.width * scale, height: size.height * scale)
    }

    var imageRect: NSRect {
        let size = scaledSize
        var origin = NSPoint(x: center.x - viewportCenter.x * size.width,
                             y: center.y - viewportCenter.y * size.height)
        // Align even odd-sized sources to whole backing pixels at 100%.
        if isActualSize, window != nil {
            let pixel = convertToBacking(origin)
            origin = convertFromBacking(NSPoint(x: pixel.x.rounded(), y: pixel.y.rounded()))
        }
        return NSRect(origin: origin, size: size)
    }

    private func positionImage(panning: Bool = false) {
        let size = scaledSize
        guard size.width > 0, size.height > 0 else {
            endPan()
            imageView.frame = .zero
            return
        }
        // In each axis, center the whole image or keep the viewport inside it.
        let x = min(0.5, bounds.width / (2 * size.width))
        let y = min(0.5, bounds.height / (2 * size.height))
        viewportCenter.x = min(1 - x, max(x, viewportCenter.x))
        viewportCenter.y = min(1 - y, max(y, viewportCenter.y))
        let rect = imageRect
        margins.update(canvas: bounds, photo: rect, enabled: isActualSize)
        if panning, let source = backingPixels, let preview = panPreview,
           let region = displayedRegion, let required = visiblePixels(in: rect, source: source),
           !region.contains(required) {
            showPanBackdrop(preview, in: rect, source: source)
            placeTile(region, in: rect, source: source)
            return
        }
        endPan()
        if !showVisibleRegion(in: rect) { showEntireImage(in: rect) }
    }

    private func showEntireImage(in rect: CGRect) {
        if displayedRegion != nil || imageView.image !== representedImage {
            displayedRegion = nil
            imageView.image = representedImage
        }
        imageView.frame = rect
    }

    func proposedRegion(for source: CGImage) -> CGRect? {
        let rect = imageRect
        guard let required = visiblePixels(in: rect, source: source) else { return nil }
        return paddedRegion(required, in: rect, source: source)
    }

    private func paddedRegion(_ required: CGRect, in rect: CGRect, source: CGImage) -> CGRect {
        let sx = rect.width / CGFloat(source.width)
        let sy = rect.height / CGFloat(source.height)
        let extent = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        return required.insetBy(dx: -96 / sx, dy: -96 / sy).integral.intersection(extent)
    }

    private func visiblePixels(in rect: CGRect, source: CGImage) -> CGRect? {
        guard textOverlay == nil,
              rect.width > bounds.width || rect.height > bounds.height,
              max(source.width, source.height) >= 1600 else { return nil }
        let sx = rect.width / CGFloat(source.width)
        let sy = rect.height / CGFloat(source.height)
        let visible = rect.intersection(bounds)
        guard !visible.isEmpty else { return nil }
        return CGRect(x: (visible.minX - rect.minX) / sx, y: (visible.minY - rect.minY) / sy,
                      width: visible.width / sx, height: visible.height / sy)
    }

    private func showVisibleRegion(in rect: CGRect) -> Bool {
        guard let source = backingPixels,
              displayedRegion != nil || rect.width > bounds.width * 1.5 || rect.height > bounds.height * 1.5,
              let required = visiblePixels(in: rect, source: source) else { return false }
        let sx = rect.width / CGFloat(source.width)
        let sy = rect.height / CGFloat(source.height)
        // A previously cropped region can grow many times larger than the viewport
        // as the user zooms in, even though it still contains all visible pixels.
        let oversized = (displayedRegion?.width ?? 0) * sx > bounds.width * 1.65 ||
                        (displayedRegion?.height ?? 0) * sy > bounds.height * 1.65
        let needsDetail = regionPixelScale < 1 && pixelScale > regionPixelScale
        if oversized || needsDetail || displayedRegion?.contains(required) != true {
            // Reuse a border while panning. Keep edges on whole source pixels.
            let region = paddedRegion(required, in: rect, source: source)
            guard let pixels = source.cropping(to: region) else { return false }
            installTile(pixels, region: region)
        }
        guard let region = displayedRegion else { return false }
        placeTile(region, in: rect, source: source)
        return true
    }

    private func placeTile(_ region: CGRect, in rect: CGRect, source: CGImage) {
        let sx = rect.width / CGFloat(source.width)
        let sy = rect.height / CGFloat(source.height)
        imageView.frame = CGRect(x: rect.minX + region.minX * sx, y: rect.minY + region.minY * sy,
                                 width: region.width * sx, height: region.height * sy)
    }

    private func installTile(_ pixels: CGImage, region: CGRect) {
        regionPixelScale = min(CGFloat(pixels.width) / region.width, CGFloat(pixels.height) / region.height)
        imageView.image = NSImage(cgImage: pixels, size: region.size)
        displayedRegion = region
    }

    private func endPan() {
        guard isUpdatingPan else { return }
        panTask?.cancel()
        panTask = nil
        panBackdrop.isHidden = true
        panBackdrop.layer?.contents = nil
        imageView.isHidden = representedImage == nil
    }

    private func showPanBackdrop(_ preview: CGImage, in rect: CGRect, source: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panBackdrop.frame = rect
        if !isUpdatingPan {
            panBackdrop.layer?.contents = preview
            panBackdrop.isHidden = false
            // Do not composite a transparent photo over itself.
            imageView.isHidden = ![.none, .noneSkipFirst, .noneSkipLast].contains(source.alphaInfo)
        }
        CATransaction.commit()
        guard panTask == nil else { return }
        panTask = Task { @MainActor [weak self] in
            // A fast swipe can cross an entire tile during one decode. Wait
            // for a pause or slower motion before preparing the next tile.
            while !Task.isCancelled {
                guard let start = self?.imageRect.origin else { return }
                try? await Task.sleep(nanoseconds: 45_000_000)
                guard !Task.isCancelled, let self, self.backingPixels === source else { return }
                let origin = self.imageRect.origin
                if max(abs(start.x - origin.x), abs(start.y - origin.y)) > 24 { continue }
                guard let region = self.proposedRegion(for: source) else {
                    self.positionImage()
                    return
                }
                let tile = await Self.prepareTile(source, region: region, pixelScale: self.pixelScale)
                guard !Task.isCancelled, self.backingPixels === source else { return }
                guard let visible = self.visiblePixels(in: self.imageRect, source: source) else {
                    self.positionImage()
                    return
                }
                guard region.contains(visible) else { continue }
                self.endPan()
                if let tile { self.installTile(tile, region: region) }
                self.positionImage()
                return
            }
        }
    }

    private func updateZoom() {
        positionImage()
        onZoom?(zoom)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let previous = bounds.size
        super.setFrameSize(newSize)
        if bounds.size != previous, image != nil { updateZoom() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, image != nil { updateZoom() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if image != nil { updateZoom() }
    }

    func fit() {
        pinchFocus = nil
        zoomMode = .fit
        viewportCenter = NSPoint(x: 0.5, y: 0.5)
        updateZoom()
    }

    func actualSize(cover: Bool = false) {
        guard image != nil else { return }
        pinchFocus = nil
        zoomMode = cover ? .nativeCover : .actualSize
        updateZoom()
    }

    func captureViewport() -> ViewportSessionState? {
        guard image != nil else { return nil }
        return ViewportSessionState(zoomMode: zoomMode, magnification: Double(zoom),
                                    centerX: Double(viewportCenter.x), centerY: Double(viewportCenter.y))
    }

    func restoreViewport(_ state: ViewportSessionState) {
        guard image != nil, state.magnification.isFinite, state.magnification > 0,
              state.centerX.isFinite, state.centerY.isFinite else { return }
        pinchFocus = nil
        zoomMode = state.zoomMode
        manualZoom = clampedZoom(CGFloat(state.magnification))
        viewportCenter = NSPoint(x: state.centerX, y: state.centerY)
        updateZoom()
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        // Preserve the regular 0.1–8× controls, extending them to reach 1:1 for
        // tiny icons and large panoramas without a jump when leaving 1:1.
        let actual = actualZoom
        return min(max(8, actual, actual * coverScale), max(min(0.1, actual), value))
    }

    // Retain a normalized anchor throughout a pinch, even when one dimension
    // is temporarily too small to pan.
    private func focus(at point: NSPoint) -> NSPoint {
        let size = scaledSize
        guard size.width > 0, size.height > 0 else { return viewportCenter }
        return NSPoint(x: viewportCenter.x + (point.x - center.x) / size.width,
                       y: viewportCenter.y + (point.y - center.y) / size.height)
    }

    func setZoom(_ value: CGFloat, at anchor: NSPoint? = nil) {
        guard image != nil, value.isFinite else { return }
        let next = clampedZoom(value)
        guard next != zoom else { return }
        let point = anchor ?? center
        let target = pinchFocus ?? focus(at: point)
        zoomMode = next == 1 ? .fit : .custom
        manualZoom = next
        let size = scaledSize
        if size.width > 0, size.height > 0 {
            viewportCenter.x = target.x - (point.x - center.x) / size.width
            viewportCenter.y = target.y - (point.y - center.y) / size.height
        }
        updateZoom()
    }

    override func magnify(with event: NSEvent) {
        swipe = PageSwipe()
        let phase = event.phase
        guard image != nil, !phase.contains(.cancelled) else { pinchFocus = nil; return }
        lastMagnification = ProcessInfo.processInfo.systemUptime
        let point = convert(event.locationInWindow, from: nil)
        if phase.contains(.began) || pinchFocus == nil { pinchFocus = focus(at: point) }
        defer { if phase.isEmpty || phase.contains(.ended) { pinchFocus = nil } }
        let minimum: CGFloat = zoom < 1 ? min(0.1, actualZoom) : 1
        let next = max(minimum, zoom * (1 + event.magnification))
        if phase.contains(.ended) && (1...1.03).contains(next) {
            fit()
        } else {
            setZoom(next, at: point)
        }
    }

    private func toggleZoom(_ event: NSEvent) {
        if zoom > 1 || isActualSize { fit() }
        else { setZoom(2, at: convert(event.locationInWindow, from: nil)) }
    }

    override func smartMagnify(with event: NSEvent) { toggleZoom(event) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { toggleZoom(event) }
    }

    private func pan(x: CGFloat, y: CGFloat) {
        let size = scaledSize
        guard size.width > 0, size.height > 0 else { return }
        viewportCenter.x -= x / size.width
        viewportCenter.y -= y / size.height
        positionImage(panning: true)
    }

    override func mouseDragged(with event: NSEvent) {
        if let window, event.locationInWindow.y >= window.frame.height - ViewerWindow.titleHeight { return }
        if zoom > 1 { pan(x: event.deltaX, y: event.deltaY) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, !isPinching else { return }
        pinchFocus = nil
        if zoom > 1 {
            swipe = PageSwipe()
            // In a flipped canvas, positive y moves the picture down. AppKit
            // has already applied the user's natural scrolling preference.
            let dy = event.scrollingDeltaY
            pan(x: event.scrollingDeltaX, y: directions.reverseVerticalPan ? -dy : dy)
        } else if let step = swipe.step(for: event) {
            turnPage(step)
        }
    }

    override func swipe(with event: NSEvent) {
        guard pinchFocus == nil, zoom <= 1, abs(event.deltaX) > abs(event.deltaY) else { return }
        turnPage(event.deltaX > 0 ? 1 : -1)
    }

    private func turnPage(_ step: Int) {
        onPage?(directions.reversePaging ? -step : step)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.043, alpha: 1).setFill()
        bounds.fill()
        guard image == nil else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.lightGray, .paragraphStyle: style
        ]
        let width = max(1, bounds.width - 48)
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let size = placeholder.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                            options: options, attributes: attrs).size
        let rect = NSRect(x: center.x - width / 2, y: center.y - ceil(size.height) / 2,
                          width: width, height: ceil(size.height))
        placeholder.draw(with: rect, options: options, attributes: attrs)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        guard let url = urls?.first, let onOpen else { return false }
        onOpen(url)
        return true
    }
}
