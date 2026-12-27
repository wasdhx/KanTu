import AppKit
import ImageIO

// One source per playing window. ImageIO composites partial frames and transparency.
// Decode just the upcoming frame on this actor while the current one is on screen.
actor GIFDecoder {
    private let source: CGImageSource
    let count: Int
    let loopCount: Int
    let firstDelay: UInt64

    static func open(_ url: URL) async -> GIFDecoder? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == "com.compuserve.gif",
              CGImageSourceGetCount(source) > 1 else { return nil }
        return GIFDecoder(source)
    }

    private init(_ source: CGImageSource) {
        self.source = source
        count = CGImageSourceGetCount(source)
        let metadata = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = metadata?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        // ImageIO reports total plays, including the first. Zero means infinite.
        loopCount = gif?[kCGImagePropertyGIFLoopCount] as? Int ?? 1
        firstDelay = Self.delay(source, at: 0)
    }

    private static func delay(_ source: CGImageSource, at index: Int) -> UInt64 {
        let metadata = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = metadata?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let seconds = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]) as? Double ?? 0
        return seconds > 0 ? UInt64(seconds * 1_000_000_000) : 100_000_000
    }

    struct Frame {
        let original: CGImage
        let rendered: CGImage
        let delay: UInt64
    }

    func frame(at index: Int, edit: PhotoEdit) -> Frame? {
        autoreleasepool {
            let options = [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: true]
            guard !Task.isCancelled,
                  let pixels = CGImageSourceCreateImageAtIndex(source, index, options as CFDictionary),
                  !Task.isCancelled, let rendered = edit.render(pixels) else { return nil }
            return Frame(original: pixels, rendered: rendered, delay: Self.delay(source, at: index))
        }
    }
}

struct GIFPlayback {
    let decoder: GIFDecoder
    var index = 0
    var cycle = 1
    var paused = false
    var finished = false
    var delay: UInt64

    init(_ decoder: GIFDecoder) {
        self.decoder = decoder
        delay = decoder.firstDelay
    }

    var nextIndex: Int? {
        if index + 1 < decoder.count { return index + 1 }
        return decoder.loopCount == 0 || cycle < decoder.loopCount ? 0 : nil
    }
}

extension ViewerController {
    func startGIFIfNeeded(_ url: URL) {
        guard url.pathExtension.lowercased() == "gif" else { return }
        gifTask = Task { [weak self] in
            let decoder = await GIFDecoder.open(url)
            guard !Task.isCancelled, let self, self.currentURL == url else { return }
            self.gifTask = nil
            guard let decoder else { return }
            self.gif = GIFPlayback(decoder)
            self.updateGIFPlayback()
            self.refreshControls()
        }
    }

    func stopGIF() {
        gifTask?.cancel()
        gifTask = nil
        gif = nil
    }

    @objc func toggleGIFPlayback() {
        guard let gif, cropView == nil, recognition == nil else { return }
        if gif.finished {
            showImage(viewport: imageView.captureViewport(), remember: false)
        } else {
            self.gif?.paused.toggle()
            updateGIFPlayback()
        }
    }

    func updateGIFButton() {
        guard let gif else { return }
        let symbol = gif.finished ? "arrow.clockwise" : gif.paused ? "play.fill" : "pause.fill"
        let help = (gif.finished ? language.replayGIF : gif.paused ? language.resumeGIF : language.pauseGIF) + "  P"
        gifButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        gifButton.toolTip = help
        gifButton.setAccessibilityLabel(help)
    }

    func updateGIFPlayback() {
        guard let gif else { return }
        gifTask?.cancel()
        gifTask = nil
        updateGIFButton()
        guard !gif.paused, !gif.finished, !window.isMiniaturized, recognition == nil,
              cropView == nil, let edit = currentEdit else { return }

        gifTask = Task { @MainActor [weak self] in
            var deadline = DispatchTime.now().uptimeNanoseconds
            while !Task.isCancelled, let state = self?.gif {
                deadline += state.delay
                guard let next = state.nextIndex else { break }
                let frame = await state.decoder.frame(at: next, edit: edit)
                guard !Task.isCancelled, let frame else { break }
                let now = DispatchTime.now().uptimeNanoseconds
                if deadline > now {
                    try? await Task.sleep(nanoseconds: deadline - now)
                } else {
                    // Avoid a burst of catch-up frames after a slow decode or system sleep.
                    deadline = now
                }
                guard !Task.isCancelled, let self else { return }
                if next == 0 { self.gif?.cycle += 1 }
                self.gif?.index = next
                self.gif?.delay = frame.delay
                self.sourcePixels = frame.original
                self.imageView.replacePixelsPreservingViewport(frame.rendered)
            }
            guard !Task.isCancelled, let self else { return }
            self.gif?.finished = true
            self.gifTask = nil
            self.updateGIFButton()
        }
    }
}
