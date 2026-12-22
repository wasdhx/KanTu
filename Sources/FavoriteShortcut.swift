import AppKit
import QuartzCore

@MainActor
final class FavoriteShortcut {
    private var pending: Task<Void, Never>?
    private var hearts: [HeartFeedback] = []
    private var lastHeart: TimeInterval?
    private var step = 0

    func cancelPending() {
        pending?.cancel()
        pending = nil
        lastHeart = nil
    }

    func cancel() {
        cancelPending()
        hearts.forEach { $0.removeFromSuperview() }
        hearts.removeAll()
        step = 0
    }

    func press(in viewer: ViewerController) {
        guard let url = viewer.currentURL, !viewer.isLoading, viewer.imageView.image != nil,
              let root = viewer.window.contentView else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let continuing = lastHeart.map { now - $0 <= 0.38 } ?? false
        guard pending != nil || continuing else {
            pending = Task { [weak self, weak viewer] in
                try? await Task.sleep(nanoseconds: 310_000_000)
                guard !Task.isCancelled, let self else { return }
                self.pending = nil
                guard let viewer, viewer.currentURL == url, viewer.cropView == nil,
                      viewer.window.attachedSheet == nil else { return }
                viewer.toggleImmersion()
            }
            return
        }
        cancelPending()
        lastHeart = now
        if !viewer.owner.favorites.contains(url.standardizedFileURL.path) { viewer.toggleFavorite() }

        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if hearts.isEmpty { step = 0 }
        // Rotation shifts the tip by 25.5 * sin(angle) points. Leave room
        // for that shift on both sides so the tips stay visibly staggered.
        let poses: [(x: CGFloat, y: CGFloat, degrees: CGFloat)] = [
            (0, 0, 0), (10, 1, -6), (-10, -1, 6), (7, -2, 9), (-7, 2, -9)
        ]
        let pose = poses[reduced ? 0 : step % poses.count]
        step += 1
        let center = CGPoint(x: root.bounds.midX + pose.x, y: root.bounds.midY + pose.y)
        let heart = HeartFeedback(frame: NSRect(x: center.x - 50, y: center.y - 50, width: 100, height: 100))
        heart.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        // Each tap has its own lifetime. Rapid taps must not accumulate views indefinitely.
        if hearts.count >= 6 { hearts.removeFirst().removeFromSuperview() }
        hearts.append(heart)
        root.addSubview(heart, positioned: .above, relativeTo: nil)
        heart.play(angle: pose.degrees * .pi / 180, reduced: reduced)
        Task { [weak self, weak heart] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let heart else { return }
            heart.removeFromSuperview()
            self?.hearts.removeAll { $0 === heart }
        }
    }
}

final class HeartFeedback: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func play(angle: CGFloat, reduced: Bool) {
        let host = CALayer()
        layer = host
        wantsLayer = true
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let pulse = CALayer()
        pulse.bounds = CGRect(x: 0, y: 0, width: 124, height: 112)
        pulse.position = center
        pulse.setAffineTransform(CGAffineTransform(rotationAngle: angle).scaledBy(x: 0.5, y: 0.5))
        host.addSublayer(pulse)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 62, y: 5))
        path.addCurve(to: CGPoint(x: 3, y: 74), control1: CGPoint(x: 47, y: 16), control2: CGPoint(x: 3, y: 45))
        path.addCurve(to: CGPoint(x: 62, y: 94), control1: CGPoint(x: 3, y: 109), control2: CGPoint(x: 39, y: 121))
        path.addCurve(to: CGPoint(x: 121, y: 74), control1: CGPoint(x: 85, y: 121), control2: CGPoint(x: 121, y: 109))
        path.addCurve(to: CGPoint(x: 62, y: 5), control1: CGPoint(x: 121, y: 45), control2: CGPoint(x: 77, y: 16))
        path.closeSubpath()
        let mask = CAShapeLayer()
        mask.path = path
        mask.frame = pulse.bounds
        let color = CAGradientLayer()
        color.frame = pulse.bounds
        color.colors = [NSColor(srgbRed: 1, green: 0.43, blue: 0.55, alpha: 1).cgColor,
                        NSColor(srgbRed: 1, green: 0.13, blue: 0.32, alpha: 1).cgColor,
                        NSColor(srgbRed: 0.91, green: 0.025, blue: 0.21, alpha: 1).cgColor]
        color.startPoint = CGPoint(x: 0.25, y: 1)
        color.endPoint = CGPoint(x: 0.75, y: 0)
        color.mask = mask
        pulse.addSublayer(color)
        pulse.shadowPath = path
        pulse.shadowRadius = 7
        pulse.shadowOpacity = 0.26
        pulse.shadowOffset = CGSize(width: 0, height: -5)
        pulse.shadowColor = NSColor(calibratedRed: 0.40, green: 0, blue: 0.1, alpha: 1).cgColor

        func animate(_ target: CALayer, _ property: String, _ values: [CGFloat], _ times: [NSNumber]) {
            let motion = CAKeyframeAnimation(keyPath: property)
            motion.values = values
            motion.keyTimes = times
            motion.duration = 0.76
            motion.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeOut), count: values.count - 1)
            motion.isRemovedOnCompletion = false
            motion.fillMode = .forwards
            target.add(motion, forKey: property)
        }
        animate(pulse, "opacity", [0, 1, 1, 0], [0, 0.13, 0.58, 1])
        if !reduced {
            animate(pulse, "transform.scale", [0.44, 0.5, 0.5], [0, 0.24, 1])
        }
    }
}
