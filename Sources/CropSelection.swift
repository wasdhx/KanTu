import AppKit

final class CropSelection: NSView {
    let pixels: CGSize
    private(set) var selection: CGRect
    var onChange: ((CGRect) -> Void)?
    private var aspect: CGFloat = 0
    private var drag: (corner: Int, from: NSPoint, start: CGRect)?
    override var isFlipped: Bool { true }
    init(pixels: CGSize) {
        self.pixels = pixels
        selection = CGRect(origin: .zero, size: pixels)
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    func preset(_ index: Int) {
        let original = pixels.width / pixels.height
        aspect = [0, original, 1, 4.0 / 3, 16.0 / 9][index]
        let r = aspect == 0 ? original : aspect
        let w = max(1, (0.86 * min(pixels.width, pixels.height * r)).rounded())
        let h = max(1, (0.86 * min(pixels.height, pixels.width / r)).rounded())
        selection = CGRect(
            x: ((pixels.width - w) / 2).rounded(), y: ((pixels.height - h) / 2).rounded(), width: w, height: h)
        changed()
    }
    private var scale: CGFloat { bounds.width / pixels.width }
    private var box: CGRect { selection.applying(.init(scaleX: scale, y: scale)) }
    private var corners: [CGPoint] {
        let r = box
        return [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY),
        ]
    }
    private func changed() {
        onChange?(selection)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    override func resetCursorRects() {
        addCursorRect(box, cursor: .openHand)
        for p in corners {
            addCursorRect(CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22), cursor: .crosshair)
        }
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let corner = corners.firstIndex { abs($0.x - p.x) < 16 && abs($0.y - p.y) < 16 }
        if corner != nil || box.contains(p) { drag = (corner ?? -1, p, selection) }
    }
    override func mouseUp(with event: NSEvent) { drag = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let drag, scale > 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let dx = ((p.x - drag.from.x) / scale).rounded()
        let dy = ((p.y - drag.from.y) / scale).rounded()
        let r = drag.start
        if drag.corner == -1 {
            selection.origin.x = min(pixels.width - r.width, max(0, r.minX + dx))
            selection.origin.y = min(pixels.height - r.height, max(0, r.minY + dy))
        } else {
            let east = [1, 2].contains(drag.corner)
            let south = drag.corner >= 2
            let x = east ? r.minX : r.maxX
            let y = south ? r.minY : r.maxY
            let maxW = east ? pixels.width - x : x
            let maxH = south ? pixels.height - y : y
            var w = r.width + (east ? dx : -dx)
            var h = r.height + (south ? dy : -dy)
            let minimum = max(1, (24 / scale).rounded())
            if aspect > 0 {
                let limit = min(maxW, maxH * aspect)
                let proposed = abs(dx) > abs(dy) * aspect ? w : h * aspect
                w = min(limit, max(minimum * max(1, aspect), proposed))
                h = w / aspect
            }
            w = min(maxW, max(aspect > 0 ? 1 : minimum, w.rounded()))
            h = min(maxH, max(aspect > 0 ? 1 : minimum, h.rounded()))
            selection = CGRect(x: east ? x : x - w, y: south ? y : y - h, width: w, height: h)
        }
        changed()
    }
    override func draw(_ dirtyRect: NSRect) {
        let mask = NSBezierPath(rect: bounds)
        mask.appendRect(box)
        mask.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.58).setFill()
        mask.fill()
        let grid = NSBezierPath()
        for t: CGFloat in [1 / 3, 2 / 3] {
            let x = box.minX + t * box.width
            let y = box.minY + t * box.height
            grid.move(to: .init(x: x, y: box.minY))
            grid.line(to: .init(x: x, y: box.maxY))
            grid.move(to: .init(x: box.minX, y: y))
            grid.line(to: .init(x: box.maxX, y: y))
        }
        NSColor.white.withAlphaComponent(0.7).setStroke()
        grid.lineWidth = 0.8
        grid.stroke()
        NSColor.white.setStroke()
        NSBezierPath(rect: box).stroke()
        let handles = NSBezierPath()
        for (i, p) in corners.enumerated() {
            let dx = min(21, box.width / 3)
            let dy = min(21, box.height / 3)
            handles.move(to: .init(x: p.x + ([1, 2].contains(i) ? -dx : dx), y: p.y))
            handles.line(to: p)
            handles.line(to: .init(x: p.x, y: p.y + (i >= 2 ? -dy : dy)))
        }
        handles.lineWidth = 4
        handles.stroke()
    }
}
