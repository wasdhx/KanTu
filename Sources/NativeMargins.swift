import AppKit
import CoreImage

// A low-resolution copy fills only the gaps around a 1:1 image. It never
// enters the editable pixels or the export, even for a transparent source.
final class NativeMargins: NSView {
    private var render: Task<Void, Never>?
    private var source: CGImage?
    private let cutout = CAShapeLayer()
    private var previousHole = CGRect.null
    private var previousSize = CGSize.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer = CALayer()
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        cutout.fillRule = .evenOdd
        layer?.mask = cutout
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func reset(to pixels: CGImage?) {
        render?.cancel()
        render = nil
        source = pixels
        isHidden = true
        layer?.contents = nil
    }

    func update(canvas: CGRect, photo: CGRect, enabled: Bool) {
        guard enabled, let source, !canvas.isEmpty, !photo.contains(canvas) else {
            isHidden = true
            return
        }
        // The canvas is flipped. The mask uses an unflipped layer.
        let r = photo.intersection(canvas)
        let hole = CGRect(x: r.minX, y: canvas.height - r.maxY, width: r.width, height: r.height)
        if previousHole != hole || previousSize != canvas.size {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frame = canvas
            cutout.frame = bounds
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(hole)
            cutout.path = path
            previousHole = hole
            previousSize = canvas.size
            CATransaction.commit()
        }
        isHidden = false
        guard layer?.contents == nil, render == nil else { return }
        render = Task { [weak self] in
            let background = await MarginRenderer.softCopy(source)
            guard !Task.isCancelled, let self, self.source === source else { return }
            self.render = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.layer?.contents = background
            CATransaction.commit()
        }
    }

}

private enum MarginRenderer {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func softCopy(_ pixels: CGImage) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let scale = min(1, 144 / CGFloat(max(pixels.width, pixels.height)))
        let image = CIImage(cgImage: pixels).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let copy = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 7.5])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.86, kCIInputContrastKey: 0.92])
        return context.createCGImage(copy, from: image.extent.integral)
    }
}
