// Adapted from SimpView v2026-12-06.848bd89, ViewerWindow.swift.
// Copyright (c) J.D. Purcell. See Vendor/SimpView/LICENSE.txt.
import AppKit

final class ViewerWindow: NSWindow {
    var keyboardNavigationHandler: ((NSEvent) -> Bool)?

    var activity: (() -> Void)?
    var exitImmersion: (() -> Bool)?
    private var resize: WindowResizeDrag?
    var resizingEdge: Bool { resize != nil }
    var manualResizeEnded: (() -> Void)?
    private var titleAnchor: CGPoint?
    static let titleHeight: CGFloat = 72

    private func isTitleSpace(_ location: NSPoint) -> Bool {
        guard let root = contentView, location.y >= root.bounds.height - Self.titleHeight else { return false }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = standardWindowButton(type), !button.isHidden,
                button.bounds.insetBy(dx: -3, dy: -3).contains(button.convert(location, from: nil))
            {
                return false
            }
        }
        var hit = root.hitTest(location)
        while let view = hit {
            if view is NSButton || view is NSPopUpButton { return false }
            hit = view.superview
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        guard attachedSheet == nil else {
            resize = nil
            titleAnchor = nil
            super.sendEvent(event)
            return
        }
        switch event.type {
        case .mouseMoved, .scrollWheel, .magnify, .smartMagnify, .swipe:
            activity?()
            if event.type != .mouseMoved && isTitleSpace(event.locationInWindow) { return }
        case .leftMouseDown:
            titleAnchor = nil
            resize = nil
            if styleMask.contains(.resizable), !styleMask.contains(.fullScreen), let screen,
               let edge = WindowEdge.allCases.first(where: { $0.area(in: frame.size).contains(event.locationInWindow) }) {
                resize = WindowResizeDrag(edge: edge, start: convertPoint(toScreen: event.locationInWindow),
                                          original: frame, screen: screen.visibleFrame)
                return
            }
            // Allow the system to track the exterior resize area as usual.
            if !NSRect(origin: .zero, size: frame.size).contains(event.locationInWindow) {
                super.sendEvent(event)
                return
            }
            if exitImmersion?() == true { return }
            activity?()
            if isTitleSpace(event.locationInWindow) {
                if !isKeyWindow { makeKeyAndOrderFront(nil) }
                titleAnchor = event.locationInWindow
                return
            }
        case .leftMouseDragged:
            if let resize {
                guard !styleMask.contains(.fullScreen) else { return }
                let next = resize.frame(at: convertPoint(toScreen: event.locationInWindow), minimum: minSize)
                if next != frame { setFrame(next, display: true, animate: false) }
                return
            }
            if let origin = titleAnchor {
                guard !styleMask.contains(.fullScreen) else { return }
                let p = convertPoint(toScreen: event.locationInWindow)
                let target = NSRect(x: p.x - origin.x, y: p.y - origin.y, width: frame.width, height: frame.height)
                let display = NSScreen.screens.first { $0.frame.contains(p) } ?? screen
                setFrameOrigin(constrainFrameRect(target, to: display).origin)
                return
            }
        case .leftMouseUp:
            if let resize {
                self.resize = nil
                if frame.size != resize.original.size { manualResizeEnded?() }
                return
            }
            if titleAnchor != nil {
                titleAnchor = nil
                activity?()
                return
            }
        default: break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Handle arrows before AppKit routes them through menu key equivalents.
        if keyboardNavigationHandler?(event) == true {
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if keyboardNavigationHandler?(event) != true {
            super.keyDown(with: event)
        }
    }
}
