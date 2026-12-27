import AppKit

@MainActor
final class PhotoWindowSizing {
    private var reference: NSRect?
    private var automatic: NSRect?
    private var changing = false
    private var manuallySized = false

    func beginPhoto() { manuallySized = false }

    func rememberManualFrame(_ frame: NSRect) {
        guard !changing else { return }
        reference = frame
        automatic = nil
        manuallySized = true
    }

    // A portrait can be much narrower than the next landscape. Keep the
    // same decode limit across automatic resizes so paging reuses preloads.
    func previewSize(for window: NSWindow) -> CGSize {
        let size = window.frame.size
        guard let reference, automatic?.size == size, let screen = window.screen,
              !window.styleMask.contains(.fullScreen) else { return size }
        let available = screen.visibleFrame.size
        let longEdge = min(max(reference.width, reference.height), max(available.width, available.height))
        return CGSize(width: max(size.width, longEdge), height: size.height)
    }

    func update(_ window: NSWindow, size: CGSize, preferences: GestureDirections) {
        guard !changing, !window.inLiveResize, !window.styleMask.contains(.fullScreen),
              !window.isMiniaturized, window.attachedSheet == nil, let display = window.screen else { return }
        let frame = window.frame
        guard preferences.followPhoto else {
            reference = frame
            automatic = nil
            manuallySized = false
            return
        }
        guard !manuallySized else { return }
        // Keep the last manually chosen long edge across portrait/landscape
        // transitions. Moving the window changes the anchor, not the long edge.
        if let last = automatic, let saved = reference, last.size == frame.size {
            if frame.origin != last.origin {
                reference = NSRect(x: frame.midX - saved.width / 2, y: frame.midY - saved.height / 2,
                                   width: saved.width, height: saved.height)
            }
        } else { reference = frame }
        guard let reference else { return }
        let target = PhotoWindowGeometry.frame(for: size, reference: reference,
            visibleFrame: display.visibleFrame, minimumSize: window.minSize,
            backingScale: display.backingScaleFactor, nativeSize: preferences.openAtNativeSize)
        changing = true
        defer { changing = false }
        if !frame.equalTo(target) {
            window.setFrame(target, display: false, animate: false)
            window.contentView?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
        }
        automatic = window.frame
    }
}

extension ViewerController {
    func followCurrentPhoto() {
        guard let edit = currentEdit, cropView == nil, recognition == nil,
              !isLoading, !switchingFullscreen, !window.resizingEdge else { return }
        sizing.update(window, size: edit.size, preferences: owner.directions)
    }

    @objc func compactMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, selector) in [(language.openFolder + "…", #selector(openFolder)), (language.openImage + "…", #selector(openFile)),
                                  (language.previous, #selector(previous)), (language.next, #selector(next)),
                                  (language.immersive, #selector(toggleImmersion)),(language.photoInfo, #selector(toggleInfo))] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x:0,y:sender.bounds.height), in: sender)
    }

    func arrangeTitles(width: CGFloat) {
        let hidden = (controlsHidden && currentURL != nil) || cropView != nil
        normalBars[0].isHidden = hidden || width < 454
        compactOpen.isHidden = hidden || width >= 454
        normalBars[1].isHidden = hidden || width < 760
        normalBars[3].isHidden = hidden || width < 396 || cropApplied
    }

    func updateInspector() {
        guard !infoPanel.isHidden else { return }
        inspector.show(currentURL, edit: currentEdit)
    }
}
