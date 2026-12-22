import AppKit

extension ViewerController {
    func refreshControls() {
        let cropping = cropView != nil
        let hidden = controlsHidden && !cropping && currentURL != nil
        imageView.acceptsImageInput = !cropping
        for bar in normalBars { bar.isHidden = hidden || cropping }
        if cropApplied {
            normalBars[2].isHidden = true
            normalBars[3].isHidden = true
        }
        for bar in cropBars { bar.isHidden = !cropping }
        if cropApplied && !hidden { cropBars[2].isHidden = false }
        if cropping { infoPanel.isHidden = true }
        arrangeTitles(width: window.contentView?.bounds.width ?? window.frame.width)
        let canBrowse = !cropping && recognition == nil && !files.isEmpty
        sidebarHandle.isHidden = hidden || !canBrowse
        // Explicit immersion can temporarily hide a pinned sidebar. Paging
        // returns to the saved browsing mode without changing that choice.
        sidebar.isHidden = !canBrowse || !sidebarVisible || manualImmersion
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = hidden
        }
        window.contentView?.needsLayout = true
    }

    func scheduleHide() {
        hideTask?.cancel()
        for view in normalBars + [sidebarHandle, compactOpen] where view.alphaValue != 1 { view.alphaValue = 1 }
        guard !controlsHidden, cropView == nil, recognition == nil, infoPanel.isHidden, currentURL != nil else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.window.attachedSheet != nil || NSEvent.pressedMouseButtons != 0 {
                self.scheduleHide()
            } else {
                let views = self.normalBars + [self.sidebarHandle, self.compactOpen]
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.20
                    for view in views where !view.isHidden { view.animator().alphaValue = 0 }
                }
                guard !Task.isCancelled else { return }
                self.hideControls()
            }
        }
    }
    func hideControls(manual: Bool = false, keepInfo: Bool = false) {
        guard currentURL != nil, cropView == nil else { return }
        dismissRecognition()
        hideTask?.cancel()
        if !keepInfo { infoPanel.isHidden = true }
        manualImmersion = manual || manualImmersion
        controlsHidden = true
        refreshControls()
    }
    func wakeControls() {
        controlsHidden = false
        manualImmersion = false
        refreshControls()
        scheduleHide()
    }
    func mouseActivity() {
        guard !manualImmersion, cropView == nil else { return }
        if controlsHidden { wakeControls() } else { scheduleHide() }
    }
    @objc func toggleInfo() {
        guard cropView == nil else { return }
        dismissRecognition()
        infoPanel.isHidden.toggle()
        updateInspector()
        if controlsHidden && infoPanel.isHidden { refreshControls() }
        else { wakeControls() }
    }
    @objc func toggleImmersion() {
        guard cropView == nil else { return }
        if manualImmersion || (controlsHidden && !sidebarVisible) {
            wakeControls()
        } else {
            hideControls(manual: true)
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, window.attachedSheet == nil else { return false }
        if event.keyCode != 49 { spaceTap.cancelPending() }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, let panel = recognition?.panel {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": panel.selectAllText(); return true
            case "c": return copyRecognizedText(to: .general)
            default: break
            }
        }
        guard modifiers.subtracting(.shift).isEmpty else { return false }
        if event.keyCode == 53 {
            pendingAction = nil
            if cropView != nil {
                cancelCrop()
            } else {
                dismissRecognition()
                infoPanel.isHidden = true
                wakeControls()
            }
            return true
        }
        if cropView != nil {
            if [36, 76].contains(event.keyCode) {
                applyCrop()
                return true
            }
            return false
        }
        if event.keyCode == 15 {
            rotate(event.modifierFlags.contains(.shift) ? 1 : -1)
            return true
        }
        guard !event.modifierFlags.contains(.shift) else { return false }
        switch event.keyCode {
        case 123, 124, 125, 126:
            // Do this even at a folder boundary, where navigate() is a no-op.
            if sidebarVisible { manualImmersion = false }
            hideControls(keepInfo: true)
            navigate([123, 126].contains(event.keyCode) ? -1 : 1, beepAtEdge: false)
        case 49:
            if !event.isARepeat { spaceTap.press(in: self) }
        case 3: toggleImmersion()
        case 8: startCrop()
        case 34: toggleInfo()
        case 35: if !event.isARepeat { toggleGIFPlayback() }
        case 37: if !event.isARepeat { toggleTextRecognition() }
        case 17: if !event.isARepeat { toggleSidebar() }
        case 18: actualSize()
        case 29: fit()
        case 24: zoomIn()
        case 27: zoomOut()
        default: return false
        }
        return true
    }
}
