import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// Coordinates always refer to pixels of the oriented source, never a scaled
// preview. Bind temporary edits to the file revision that supplied the pixels.
struct PhotoEdit: Equatable {
    let source: CGSize
    let version: ImagePreloadCache.FileVersion?
    var region: CGRect
    var turn = 0
    init(_ size: CGSize, version: ImagePreloadCache.FileVersion? = nil) {
        source = size
        self.version = version
        region = CGRect(origin: .zero, size: size)
    }
    var changed: Bool { turn != 0 || region != CGRect(origin: .zero, size: source) }
    var size: CGSize { turn % 2 == 0 ? region.size : CGSize(width: region.height, height: region.width) }

    mutating func crop(_ box: CGRect) {
        let r = box.intersection(CGRect(origin: .zero, size: size))
        guard !r.isEmpty else { return }
        let local: CGRect
        switch turn {
        case 1: local = CGRect(x: r.minY, y: region.height - r.maxX, width: r.height, height: r.width)
        case 2:
            local = CGRect(x: region.width - r.maxX, y: region.height - r.maxY, width: r.width, height: r.height)
        case 3: local = CGRect(x: region.width - r.maxY, y: r.minX, width: r.height, height: r.width)
        default: local = r
        }
        region = local.offsetBy(dx: region.minX, dy: region.minY)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
    func render(_ original: CGImage) -> CGImage? {
        guard changed else { return original }
        let sx = CGFloat(original.width) / source.width
        let sy = CGFloat(original.height) / source.height
        let pixels = region.applying(CGAffineTransform(scaleX: sx, y: sy)).integral
        guard let cropped = original.cropping(to: pixels) else { return nil }
        guard turn != 0 else { return cropped }
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let rotated = CIImage(cgImage: cropped).oriented(orientations[turn])
        let hdr = ViewerImage(cgImage: original).isHDR || original.bitmapInfo.contains(.floatComponents)
        let rgb = original.colorSpace?.model == .rgb ? original.colorSpace : nil
        let space = hdr ? CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) : rgb
        return Self.context.createCGImage(
            rotated, from: rotated.extent,
            format: hdr || original.bitsPerComponent > 8 ? .RGBAh : .RGBA8,
            colorSpace: space ?? CGColorSpaceCreateDeviceRGB(), deferred: true)
    }
}

@MainActor
extension ViewerController {
    var currentEdit: PhotoEdit? {
        guard let url = currentURL, let source = sourcePixels else { return nil }
        let size = previewOriginalSize ?? CGSize(width: source.width, height: source.height)
        if let edit = edits[url], edit.source == size { return edit }
        return PhotoEdit(size, version: pipeline.displayedVersion)
    }

    func displayEdit(_ edit: PhotoEdit) {
        guard let url = currentURL, let source = sourcePixels else { return }
        guard let pixels = edit.render(source) else {
            NSSound.beep()
            return
        }
        dismissRecognition(recheckResolution: false)
        if currentEdit?.size != edit.size { sizing.beginPhoto() }
        let changed = edits[url] != nil || edit.changed
        edits[url] = edit.changed ? edit : nil
        imageView.displayPhoto(pixels, logicalSize: edit.size)
        followCurrentPhoto()
        if changed && owner.directions.openAtNativeSize {
            imageView.actualSize(cover: owner.directions.fillGaps)
        }
        updateGIFPlayback()
        if changed { sidebar.updateEdit(edits[url], for: url) }
        updateStatus()
        updateButtons()
    }

    @objc func rotateLeft() { rotate(-1) }
    @objc func rotateRight() { rotate(1) }
    func rotate(_ direction: Int) {
        guard !isLoading, cropView == nil, var edit = currentEdit else { return }
        edit.turn = (edit.turn + direction + 4) % 4
        displayEdit(edit)
        wakeControls()
    }
    @objc func resetEdits() {
        guard !isLoading, cropView == nil, let edit = currentEdit else { return }
        displayEdit(PhotoEdit(edit.source))
        wakeControls()
    }

    @objc func startCrop() {
        guard !isLoading, cropView == nil, let edit = currentEdit, let root = window.contentView else { return }
        guard !deferUntilOriginal(.crop) else { return }
        clearConfirmation()
        infoPanel.isHidden = true
        let crop = CropSelection(pixels: edit.size)
        cropView = crop
        dismissRecognition()
        viewportBeforeCrop = imageView.captureViewport()
        imageView.fit()
        crop.onChange = { [weak self] rect in self?.updateCropLabel(rect) }
        updateGIFPlayback()
        root.addSubview(crop, positioned: .above, relativeTo: imageView)
        resetCrop()
        wakeControls()
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
    }
    func updateCropLabel(_ rect: CGRect) {
        cropLabel.stringValue = "\(language.crop)    \(Int(rect.width)) × \(Int(rect.height)) px"
    }
    @objc func resetCrop() {
        ratios.selectedSegment = 0
        cropView?.preset(0)
    }
    @objc func changeRatio() { cropView?.preset(ratios.selectedSegment) }
    @objc func cancelCrop() { endCrop(apply: false) }
    func clearConfirmation() {
        confirmationTask?.cancel()
        cropApplied = false
        applyButton.title = language.applyCrop
    }
    @objc func applyCrop() {
        guard cropView != nil else { return }
        applyButton.title = language.applying
        applyButton.displayIfNeeded()
        endCrop(apply: true)
    }
    func endCrop(apply: Bool) {
        guard let crop = cropView else { return }
        crop.removeFromSuperview()
        cropView = nil
        window.contentView?.needsLayout = true
        window.contentView?.layoutSubtreeIfNeeded()
        if apply, var edit = currentEdit {
            edit.crop(crop.selection)
            displayEdit(edit)
            if currentEdit == edit {
                cropApplied = true
                applyButton.title = language.applied
                confirmationTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_150_000_000)
                    guard !Task.isCancelled, let self else { return }
                    self.clearConfirmation()
                    self.refreshControls()
                }
            }
        } else if let viewportBeforeCrop {
            imageView.restoreViewport(viewportBeforeCrop)
        }
        viewportBeforeCrop = nil
        checkDisplayResolution()
        if !apply { updateGIFPlayback() }
        wakeControls()
    }

    @objc func exportCopy() {
        guard !isLoading, cropView == nil, let url = currentURL, !deferUntilOriginal(.export),
            let image = imageView.image,
            let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + language.editedSuffix
        panel.prompt = language.saveCopy
        panel.beginSheetModal(for: window) { [weak self] response in
            self?.checkDisplayResolution()
            guard response == .OK, let target = panel.url, let self else { return }
            do {
                try Self.writeCopy(pixels, to: target, original: url)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = self.language.saveFailed
                alert.beginSheetModal(for: self.window)
            }
        }
    }
    static func writeCopy(_ pixels: CGImage, to target: URL, original: URL) throws {
        guard target.resolvingSymlinksInPath() != original.resolvingSymlinksInPath() else {
            throw CocoaError(.fileWriteFileExists)
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, pixels, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        try (data as Data).write(to: target, options: .withoutOverwriting)
    }
}
