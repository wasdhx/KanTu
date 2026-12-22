import AppKit

enum OriginalAction { case crop, text, export }

extension ViewerController {
    func cancelOriginal() {
        rawSettleTask?.cancel()
        rawSettleTask = nil
        isCameraPreview = false
        releaseOriginalTask?.cancel()
        releaseOriginalTask = nil
        fittedPreview = nil
        originalTask?.cancel()
        originalTask = nil
        pendingAction = nil
        previewOriginalSize = nil
    }

    // Page changes cancel this timer. Even with automatic 1:1 viewing enabled
    // we only develop the RAW that the user actually pauses on.
    func scheduleRAWDevelopment() {
        isCameraPreview = true
        rawSettleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled, let self, self.isCameraPreview else { return }
            self.loadOriginal()
        }
    }

    func checkDisplayResolution() {
        releaseOriginalTask?.cancel()
        releaseOriginalTask = nil
        guard !isLoading, !isCameraPreview else { return }
        if let fittedPreview {
            // On a second pinch, reuse both the small preview for interaction
            // and the already decoded original for the next resting position.
            if imageView.isPinching, canSwapPixels, let original = sourcePixels {
                returnToPreview(duringPinch: true)
                loadOriginal(reusing: ViewerImage(cgImage: original))
                return
            }
            // Keep native pixels during edits, OCR and 1:1.
            guard canReturnToPreview(fittedPreview) else { return }
            if imageView.zoom <= 1 {
                returnToPreview()
            } else {
                releaseOriginalTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled else { return }
                    self?.returnToPreview()
                }
            }
            return
        }
        guard let size = previewOriginalSize, let preview = sourcePixels else { return }
        let available = min(CGFloat(preview.width) / size.width, CGFloat(preview.height) / size.height)
        if imageView.isActualSize || imageView.pixelScale > available * 1.001 {
            loadOriginal()
        } else if pendingAction == nil, originalTask != nil {
            originalTask?.cancel()
            originalTask = nil
            updateStatus()
        }
    }

    private func returnToPreview(duringPinch: Bool = false) {
        guard let preview = fittedPreview, duringPinch || canReturnToPreview(preview),
              let edit = currentEdit, let pixels = edit.render(preview.cgImage) else { return }
        sourcePixels = preview.cgImage
        previewOriginalSize = preview.originalSize
        fittedPreview = nil
        releaseOriginalTask = nil
        isHDR = preview.isHDR
        imageView.replacePixelsPreservingViewport(pixels, logicalSize: edit.size)
        updateZoomLabel()
    }

    private var canSwapPixels: Bool {
        !imageView.isActualSize && cropView == nil && viewportBeforeCrop == nil &&
        recognition == nil && pendingAction == nil && window.attachedSheet == nil
    }

    private func canReturnToPreview(_ preview: ViewerImage) -> Bool {
        guard canSwapPixels else { return false }
        let available = min(CGFloat(preview.cgImage.width) / preview.originalSize.width,
                            CGFloat(preview.cgImage.height) / preview.originalSize.height)
        return imageView.pixelScale <= available * 1.001
    }

    // The menu and keyboard use the same entry points. Only the most recent
    // requested action may run, and only after this exact photo has resolved.
    func deferUntilOriginal(_ action: OriginalAction) -> Bool {
        guard previewOriginalSize != nil else { return false }
        pendingAction = action
        status.stringValue = "正在读取原图…"
        loadOriginal()
        return true
    }

    func loadOriginal(reusing cached: ViewerImage? = nil) {
        guard originalTask == nil, let url = currentURL, let size = previewOriginalSize else { return }
        rawSettleTask?.cancel()
        rawSettleTask = nil
        if !isCameraPreview { status.stringValue = "正在读取原图…" }
        originalTask = Task { @MainActor [weak self, pipeline, isCameraPreview] in
            let original: ViewerImage?
            if let cached { original = cached }
            else { original = await pipeline.original(at: url, cameraRAW: isCameraPreview) }
            guard !Task.isCancelled, let self, self.currentURL == url else { return }
            // The active sensor area can differ from the advertised size.
            // The cache has verified the file revision on both sides of decoding.
            guard let original, isCameraPreview || original.originalSize == size else {
                self.originalTask = nil
                self.pendingAction = nil
                self.status.stringValue = "原图读取失败，请重新打开"
                return
            }
            var prepared: (CGRect, CGImage)?
            let resolved: CGImage
            while true {
                // Decode concurrently, but never swap surfaces during a pinch.
                while self.imageView.isPinching && self.pendingAction == nil {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: 16_000_000)
                }
                guard !Task.isCancelled, self.currentURL == url else { return }
                guard let edit = self.currentEdit, let pixels = edit.render(original.cgImage) else {
                    self.originalTask = nil
                    self.pendingAction = nil
                    self.status.stringValue = "原图读取失败，请重新打开"
                    return
                }
                if self.pendingAction == nil, !original.isHDR, original.originalSize == size,
                   let region = self.imageView.proposedRegion(for: pixels) {
                    let tile = await ImageView.prepareTile(pixels, region: region, pixelScale: self.imageView.pixelScale)
                    guard !Task.isCancelled, self.currentURL == url else { return }
                    if self.currentEdit != edit || self.imageView.isPinching ||
                       self.imageView.proposedRegion(for: pixels) != region { continue }
                    if let tile { prepared = (region, tile) }
                }
                resolved = pixels
                break
            }
            self.originalTask = nil
            let action = self.pendingAction
            self.pendingAction = nil
            // Never revert to the camera's JPEG after the RAW has developed.
            if !isCameraPreview, let preview = self.sourcePixels {
                self.fittedPreview = ViewerImage(cgImage: preview, originalSize: size)
            }
            self.isCameraPreview = false
            self.previewOriginalSize = nil
            self.sourcePixels = original.cgImage
            self.isHDR = original.isHDR
            if original.originalSize != size, var edit = self.edits[url], edit.source != original.originalSize {
                // A rotation can be made while waiting. Crops always wait for the original.
                let turn = edit.turn
                edit = PhotoEdit(original.originalSize, version: edit.version)
                edit.turn = turn
                self.edits[url] = edit
                self.sidebar.updateEdit(edit, for: url)
            }
            self.imageView.replacePixelsPreservingViewport(resolved, prepared: prepared,
                                                           reusePreviewForPan: !isCameraPreview)
            if original.originalSize != size { self.followCurrentPhoto() }
            self.updateZoomLabel()
            self.updateStatus()
            guard self.window.attachedSheet == nil else { return }
            switch action {
            case .crop: self.startCrop()
            case .text: self.toggleTextRecognition()
            case .export: self.exportCopy()
            case nil: self.checkDisplayResolution()
            }
        }
    }
}

extension ImageView {
    // A crop can still refer to the compressed backing of an entire JPEG.
    // Resolve only the visible SDR tile off the main thread. Preserve the
    // original color space and leave HDR and high-bit-depth pixels untouched.
    nonisolated static func prepareTile(_ source: CGImage, region: CGRect,
                                                pixelScale: CGFloat) async -> CGImage? {
        // At low magnification even a visible region can contain tens of
        // millions of pixels. Keep some headroom, and use native pixels at 1:1.
        let scale = min(1, pixelScale * 1.25)
        let width = Int(ceil(region.width * scale))
        let height = Int(ceil(region.height * scale))
        guard source.bitsPerComponent == 8, width > 0, height > 0, width <= 24_000_000 / height,
              let space = source.colorSpace, space.model == .rgb,
              let tile = source.cropping(to: region), !Task.isCancelled,
              let bitmap = CGContext(data: nil, width: width, height: height,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(tile, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bitmap.makeImage()
    }
}
