import AppKit

// Keep the full-resolution HDR canvas in AppKit. Only the floating controls
// use glass. No screenshot of the image or second renderer is needed.
final class ViewerSurface: NSView {
    var arrange: (() -> Void)?
    override func resetCursorRects() {
        super.resetCursorRects()
        guard let window, window.styleMask.contains(.resizable), !window.styleMask.contains(.fullScreen) else { return }
        for edge in WindowEdge.allCases {
            addCursorRect(edge.area(in: bounds.size), cursor: edge.cursor)
        }
    }
    override func layout() {
        super.layout()
        arrange?()
    }
}

private final class ToolButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.white.withAlphaComponent(0.105).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 3), xRadius: 16, yRadius: 16).fill()
        }
        super.draw(dirtyRect)
    }
}

extension ViewerController {
    private func button(
        _ symbol: String, _ help: @escaping (AppLanguage) -> String, _ action: Selector,
        text: ((AppLanguage) -> String)? = nil, width: CGFloat = 40
    ) -> NSButton {
        let b = ToolButton(title: "", target: self, action: action)
        b.isBordered = false
        b.focusRingType = .none
        b.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        b.contentTintColor = .white
        (b.cell as? NSButtonCell)?.highlightsBy = []
        if !symbol.isEmpty {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = .imageOnly
            b.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        }
        toolbarLabels.append { language in
            let label = help(language)
            b.setAccessibilityLabel(label)
            b.toolTip = label
            if let text { b.title = text(language) }
        }
        b.frame.size = CGSize(width: width, height: 40)
        return b
    }

    private func group(_ items: NSView..., radius: CGFloat = 20, tint: CGFloat = 0.19, height: CGFloat = 40) -> NSView {
        let body = NSView()
        var x: CGFloat = 3
        for item in items {
            item.frame.origin = CGPoint(x: x, y: (height - item.frame.height) / 2)
            body.addSubview(item)
            x += item.frame.width
        }
        let frame = NSRect(x: 0, y: 0, width: x + 3, height: height)
        body.frame = frame
        body.autoresizingMask = [.width, .height]
        let surface: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.style = .clear
            glass.cornerRadius = radius
            glass.tintColor = NSColor(white: 0.045, alpha: tint)
            glass.contentView = body
            surface = glass
        } else {
            let blur = NSVisualEffectView(frame: frame)
            blur.blendingMode = .withinWindow
            blur.material = .hudWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = radius
            blur.layer?.masksToBounds = true
            blur.addSubview(body)
            surface = blur
        }
        surface.appearance = NSAppearance(named: .darkAqua)
        return surface
    }

    func recognitionSurface(_ panel: TextRecognitionPanel) -> NSView {
        let surface = group(panel, radius: 22, tint: 0.48, height: panel.frame.height)
        panel.autoresizingMask = [.width, .height]
        return surface
    }

    func buildInterface() {
        let root = ViewerSurface()
        window.contentView = root
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // Let AppKit lay out the traffic lights in a full-height title row.
        // The glass controls stay in the transparent content view.
        let toolbar = NSToolbar(identifier: "ViewerTitleRow")
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        window.backgroundColor = .black
        window.acceptsMouseMovedEvents = true
        window.minSize = NSSize(width: 300, height: 320)
        window.activity = { [weak self] in self?.mouseActivity() }
        window.exitImmersion = { [weak self] in
            guard let self, self.manualImmersion else { return false }
            self.wakeControls()
            return true
        }
        let folder = button("folder", { $0.openFolder + "… ⇧⌘O" }, #selector(openFolder))
        let file = button("photo", { $0.openImage + "… ⌘O" }, #selector(openFile))
        let info = button("info.circle", { $0.photoInfo + "  I" }, #selector(toggleInfo))
        previousButton = button("chevron.left", \.previous, #selector(previous))
        nextButton = button("chevron.right", \.next, #selector(next))
        favoriteButton = button("heart", \.favoriteHint, #selector(toggleFavorite))
        actualButton = button("", { $0.actualSize + "  ⌘0" }, #selector(actualSize), width: 68)
        zoomButtons = [
            button("minus", { $0.zoomOut + " ⌘−" }, #selector(zoomOut)), actualButton,
            button("plus", { $0.zoomIn + " ⌘+" }, #selector(zoomIn)),
            button("arrow.up.left.and.arrow.down.right.rectangle", { $0.fit + " ⌘9" }, #selector(fit)),
        ]
        rangePicker.target = self
        rangePicker.action = #selector(changeRange)
        rangePicker.isBordered = false
        rangePicker.frame.size = CGSize(width: 118, height: 26)
        sidebarButton = button("sidebar.right", \.thumbnails, #selector(toggleSidebar))
        sidebarArrow = button("chevron.right", \.thumbnails, #selector(toggleSidebar), width: 26)
        sidebarArrow.frame.size.height = 32
        sidebarArrow.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        sidebarHandle = group(sidebarArrow, radius: 16, tint: 0.26, height: 32)
        let favorites = button("heart.text.square", { $0.openFavorites + " ⇧⌘D" }, #selector(showFavorites))
        if favorites.image == nil {
            favorites.image = NSImage(systemSymbolName: "heart.circle", accessibilityDescription: nil)
        }
        let immerse = button("viewfinder", { $0.immersive + "  " + $0.spaceKey }, #selector(toggleImmersion), width: 34)
        let settings = button("gearshape", { $0.settings + " ⌘," }, #selector(showSettings))
        let recognize = button("text.viewfinder", { $0.recognize + "  L" }, #selector(toggleTextRecognition))
        if recognize.image == nil {
            recognize.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: nil)
        }
        editButtons = [
            button("rotate.left", { $0.rotateLeft + " 90°  R" }, #selector(rotateLeft)),
            button("rotate.right", { $0.rotateRight + " 90°  ⇧R" }, #selector(rotateRight)),
            button("crop", { $0.crop + "  C" }, #selector(startCrop)), recognize,
        ]
        // Leave room for an English filename and the page count, while
        // keeping the arrows fixed as the user browses different filenames.
        status.frame.size = CGSize(width: 184, height: 19)
        status.lineBreakMode = .byTruncatingMiddle
        status.maximumNumberOfLines = 1
        status.alignment = .center
        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.textColor = .white
        let open = group(folder, file, info)
        compactOpen = group(button("ellipsis", \.more, #selector(compactMenu(_:)), width: 32),
                            button("info.circle", { $0.photoInfo + "  I" }, #selector(toggleInfo), width: 32))
        let title = group(previousButton, status, nextButton)
        actionItems = [favoriteButton, favorites, sidebarButton, settings]
        let actions = group(favoriteButton, favorites, sidebarButton, settings)
        let fullscreen = group(immerse)
        let zoom = group(zoomButtons[0], actualButton, zoomButtons[2], zoomButtons[3])
        let edit = group(editButtons[0], editButtons[1], editButtons[2], recognize)
        let reset = group(
            button("arrow.counterclockwise", \.revert, #selector(resetEdits)),
            button("square.and.arrow.up", { $0.savePNG + " ⇧⌘S" }, #selector(exportCopy)))
        gifButton = button("pause.fill", { $0.pauseGIF + "  P" }, #selector(toggleGIFPlayback))
        normalBars = [open, title, actions, fullscreen, zoom, edit, reset, group(gifButton)]
        let new = button("plus.rectangle.on.rectangle", { $0.newWindow + " ⌘N" }, #selector(newWindow))
        inspector.configure(viewer: self, newButton: new)
        infoPanel = group(inspector, radius: 22, tint: 0.56, height: inspector.frame.height)
        inspector.autoresizingMask = [.width, .height]
        if #available(macOS 26, *), let glass = infoPanel as? NSGlassEffectView {
            glass.style = .regular
        }
        infoPanel.isHidden = true

        let cancel = button("", \.cancelCrop, #selector(cancelCrop), text: \.cancel, width: 56)
        let resetCropButton = button("", \.resetCrop, #selector(resetCrop), text: \.reset, width: 48)
        applyButton = button("", { $0.applyCrop + "  ↩" }, #selector(applyCrop), text: \.applyCrop, width: 84)
        cropLabel.frame.size = CGSize(width: 200, height: 20)
        cropLabel.textColor = .white
        cropLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        cropLabel.alignment = .center
        ratios.target = self
        ratios.action = #selector(changeRatio)
        let ratioBar = group(ratios, radius: 19, tint: 0.24, height: 38)
        if #available(macOS 26, *), let glass = ratioBar as? NSGlassEffectView {
            glass.style = .regular
            glass.tintColor = NSColor(white: 0.42, alpha: 0.12)
            // The bar sits below the photo on a black canvas. Keep a fine
            // highlight on the glass edge even with no photo behind it.
            glass.contentView?.wantsLayer = true
            glass.contentView?.layer?.cornerRadius = glass.cornerRadius
            glass.contentView?.layer?.borderWidth = 0.75
            glass.contentView?.layer?.borderColor = NSColor.white.withAlphaComponent(0.26).cgColor
        }
        let commit = group(applyButton)
        if #available(macOS 26, *), let glass = commit as? NSGlassEffectView { glass.tintColor = .systemBlue }
        cropBars = [group(cancel, resetCropButton), cropLabel, commit, ratioBar]
        imageView.registerForDraggedTypes([.fileURL])
        root.addSubview(imageView)
        root.addSubview(sidebar)
        root.addSubview(sidebarHandle)
        for v in normalBars + cropBars + [compactOpen, infoPanel] { root.addSubview(v) }
        root.arrange = { [weak self] in self?.arrangeInterface() }
        root.needsLayout = true
        refreshControls()
    }

    func arrangeInterface() {
        guard let root = window.contentView else { return }
        let w = root.bounds.width
        let h = root.bounds.height
        arrangeTitles(width: w)
        let compactPanel = h < 415 && (!infoPanel.isHidden || recognition != nil)
        let hideLower = compactPanel || cropView != nil || (controlsHidden && currentURL != nil)
        normalBars[4].isHidden = hideLower
        normalBars[5].isHidden = hideLower
        normalBars[6].isHidden = hideLower || currentURL.flatMap { edits[$0] } == nil || isLoading
        normalBars[7].isHidden = hideLower || gif == nil || recognition != nil
        let lower = normalBars.dropFirst(4).filter { !$0.isHidden }
        var lines: [[NSView]] = [[]]
        var used: CGFloat = 0
        for bar in lower {
            if used + bar.frame.width > w - 20 { lines.append([]); used = 0 }
            lines[lines.count-1].append(bar)
            used += bar.frame.width + 10
        }
        let extra = CGFloat(lines.count - 1) * 46
        if let surface = recognition?.surface, w < 610 {
            let height = min(240, h - extra - (compactPanel ? 136 : 192), ((h - extra) * 0.50).rounded())
            let bottom: CGFloat = compactPanel ? 16 : 77 + extra
            surface.frame = NSRect(x: 16, y: bottom, width: w - 32, height: height)
            imageView.frame = NSRect(x: 16, y: height + bottom + 7, width: w - 32, height: max(45, h - height - bottom - 70))
        } else if let surface = recognition?.surface {
            let width = min(380, max(278, (w * 0.31).rounded()))
            surface.frame = NSRect(x: w - width - 20, y: 78, width: width, height: h - 156)
            imageView.frame = NSRect(x: 20, y: 78, width: surface.frame.minX - 40, height: h - 156)
        } else {
            imageView.frame = cropView == nil ? root.bounds : root.bounds.insetBy(dx: 48, dy: 82)
        }
        if let cropView { cropView.frame = imageView.convert(imageView.imageRect, to: root) }
        // The system can change the title height on another macOS version.
        // In full screen the native title bar can slide offscreen independently.
        let centerY: CGFloat
        if !window.styleMask.contains(.fullScreen),
           let close = window.standardWindowButton(.closeButton), close.window === window {
            centerY = close.convert(close.bounds, to: root).midY
        } else {
            centerY = h - 26
        }
        func placeTitle(_ view: NSView, _ x: CGFloat) {
            let y = centerY - view.frame.height / 2
            let scale = window.backingScaleFactor
            view.setFrameOrigin(CGPoint(x: x.rounded(), y: (y * scale).rounded() / scale))
        }
        func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat) {
            view.setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
        }
        let actionWidth: CGFloat = w < 350 ? 29 : 40
        if normalBars[2].frame.width != 4 * actionWidth + 6 {
            normalBars[2].setFrameSize(NSSize(width: 4 * actionWidth + 6, height: 40))
            for (i, item) in actionItems.enumerated() {
                item.frame = NSRect(x: 3 + CGFloat(i) * actionWidth, y: 0, width: actionWidth, height: 40)
            }
        }
        placeTitle(normalBars[0], 90)
        placeTitle(compactOpen, 86)
        placeTitle(normalBars[1], (w - normalBars[1].frame.width) / 2)
        placeTitle(normalBars[3], w - 54)
        let trailing = normalBars[3].isHidden ? w - 13 : normalBars[3].frame.minX - 8
        placeTitle(normalBars[2], trailing - normalBars[2].frame.width)
        for (row, bars) in lines.enumerated() {
            let rowWidth = bars.reduce(CGFloat.zero) { $0 + $1.frame.width + 10 } - 10
            var x = (w - rowWidth) / 2
            for bar in bars {
                place(bar, x, 16 + CGFloat(row) * 46)
                x += bar.frame.width + 10
            }
        }
        let narrowInfo = !infoPanel.isHidden && w < 348
        // In compact windows the toggle sits above the filmstrip. Leave enough
        // room for both the title buttons and the toggle when adding two rows.
        let stackedHandle = !infoPanel.isHidden && !sidebar.isHidden && w < 500
        let margin = stackedHandle ? 184.0 : 125.0
        let sideScale: CGFloat = min(narrowInfo ? 0.5 : (w < 570 ? 0.68 : (w < 740 ? 0.84 : 1)),
                                     max(0.45, (h - margin - extra) / 234))
        let reserved = max(166 + 2 * extra, margin + extra + 12 * sideScale)
        let rows = max(3, min(7, 2 * Int(max(0, ((h - reserved) / sideScale - 74) / 148)) + 1))
        let height = CGFloat(rows * 74 + 12)
        let sideW = 118 * sideScale
        let sideH = height * sideScale
        let sideEdge = w - (sideScale == 1 ? 20 : 10)
        sidebar.frame = NSRect(x: sideEdge - sideW, y: ((h - sideH + extra) / 2).rounded(), width: sideW, height: sideH)
        sidebar.bounds = NSRect(x: 0, y: 0, width: 118, height: height)
        let edge = sidebarVisible ? sidebar.frame.minX - 5 : sideEdge
        place(sidebarHandle, edge - sidebarHandle.frame.width, sidebar.frame.midY - sidebarHandle.frame.height / 2)
        let top = h - 59
        let panelHeight = min(inspector.desiredHeight, top - (compactPanel ? 14 : 68 + extra))
        let available = sidebar.isHidden ? (sidebarHandle.isHidden ? w : sidebarHandle.frame.minX) : sidebar.frame.minX
        let panelWidth = min(312, available - 16)
        infoPanel.frame = NSRect(x: min(20, (available - panelWidth) / 2), y: top - panelHeight,
                                 width: panelWidth, height: panelHeight)
        if !infoPanel.isHidden && !sidebar.isHidden && sidebarHandle.frame.intersects(infoPanel.frame) {
            place(sidebarHandle, sidebar.frame.midX - sidebarHandle.frame.width / 2, sidebar.frame.maxY + 6)
        }
        placeTitle(cropBars[0], 86)
        if w < 650 {
            place(cropBars[1], (w - cropBars[1].frame.width) / 2, h - 74)
        } else {
            placeTitle(cropBars[1], (w - cropBars[1].frame.width) / 2)
        }
        placeTitle(cropBars[2], w - cropBars[2].frame.width - (w < 320 ? 7 : 14))
        place(cropBars[3], (w - cropBars[3].frame.width) / 2, 21)
    }

    func updateSidebarButtons() {
        let label = sidebarVisible && recognition == nil ? language.hideThumbnails : language.showThumbnails
        sidebarArrow.image = NSImage(systemSymbolName: sidebarVisible ? "chevron.right" : "chevron.left",
                                     accessibilityDescription: label)
        sidebarButton.contentTintColor = .white.withAlphaComponent(sidebarVisible && recognition == nil ? 1 : 0.6)
        for button in [sidebarArrow!, sidebarButton!] {
            button.toolTip = label + "  T / ⌘T"
            button.setAccessibilityLabel(label)
        }
    }

    func updateButtons() {
        let favorite = currentURL.map { owner.favorites.contains($0.standardizedFileURL.path) } ?? false
        favoriteButton.image = NSImage(
            systemSymbolName: favorite ? "heart.fill" : "heart", accessibilityDescription: nil)
        favoriteButton.contentTintColor = favorite ? .systemPink : .white
        favoriteButton.isEnabled = currentURL != nil
        favoriteButton.setAccessibilityLabel(favorite ? language.favorited : language.favorite)
        previousButton.isEnabled = index > 0
        nextButton.isEnabled = index + 1 < files.count
        (zoomButtons + editButtons).forEach { $0.isEnabled = !isLoading && imageView.image != nil }
        sidebarButton.isEnabled = !files.isEmpty
        refreshControls()
    }

    func updateStatus() {
        guard let url = currentURL else { return }
        statusMessage = nil
        status.stringValue = "\(url.lastPathComponent)    \(index+1) / \(files.count)"
        status.toolTip = url.path
        if !isLoading && imageView.image == nil { status.stringValue += " · " + language.openFailed }
        if favoritesMode && owner.favorites.count > files.count {
            status.toolTip = url.path + " · " + language.unavailable(owner.favorites.count - files.count)
        }
        updateInspector()
    }

    func updateZoomLabel() {
        let hint = imageView.zoom > 1 ? language.panHint : language.zoomHint
        guard imageView.image != nil else {
            gestures.stringValue = hint
            inspector.gestureHelp.toolTip = hint
            actualButton?.title = "100%"
            return
        }
        let percent = imageView.pixelScale * 100
        let text = String(format: percent < 10 ? "%.1f%%" : "%.0f%%", percent)
        actualButton?.title = text
        let hdr =
            isHDR
            ? ((window.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
                ? "HDR   ·   " : language.hdrOnSDR + "   ·   ") : ""
        gestures.stringValue = hdr + text + "   ·   " + hint
        inspector.gestureHelp.toolTip = gestures.stringValue
    }
}
