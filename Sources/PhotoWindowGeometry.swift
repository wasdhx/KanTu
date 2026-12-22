import Foundation
import CoreGraphics

enum PhotoWindowGeometry {
    /// The viewer uses a full-size content view. Supply the oriented image
    /// dimensions in pixels, and the last user-selected frame in screen points.
    /// Keep that reference stable across automatic resizes and page changes.
    static func frame(
        for pixels: CGSize,
        reference: CGRect,
        visibleFrame: CGRect,
        minimumSize: CGSize,
        backingScale: CGFloat = 1,
        nativeSize: Bool = false
    ) -> CGRect {
        guard visibleFrame.isFiniteRectangle else { return reference }
        let base = reference.isFiniteRectangle ? reference : visibleFrame
        let scale = backingScale.isFinite && backingScale > 0 ? backingScale : 1

        // Do the layout in physical pixels so odd-sized Retina images can
        // stay at exactly 1:1. Screen coordinates can be negative.
        let left = ceil(visibleFrame.minX * scale)
        let bottom = ceil(visibleFrame.minY * scale)
        let right = floor(visibleFrame.maxX * scale)
        let top = floor(visibleFrame.maxY * scale)
        guard right > left, top > bottom else { return visibleFrame }
        let availableW = right - left
        let availableH = top - bottom
        let minW = min(availableW, max(1, ceil(minimumSize.width * scale)))
        let minH = min(availableH, max(1, ceil(minimumSize.height * scale)))
        var width = base.width * scale
        var height = base.height * scale

        if pixels.width.isFinite, pixels.height.isFinite, pixels.width > 0, pixels.height > 0 {
            // Reuse the user's long edge in either orientation. Constrain
            // both dimensions with one factor before rounding to whole pixels.
            let preferred = max(width, height) / max(pixels.width, pixels.height)
            let minimum = max(minW / pixels.width, minH / pixels.height)
            let maximum = min(availableW / pixels.width, availableH / pixels.height)
            let factor = min(maximum, nativeSize ? 1 : .infinity, max(minimum, preferred))
            width = pixels.width * factor
            height = pixels.height * factor
        }

        // A tiny photo or extreme panorama may not accommodate the controls.
        // Clamp the window alone, leaving image scale and pixel aspect intact.
        width = min(availableW, max(minW, width.rounded()))
        height = min(availableH, max(minH, height.rounded()))
        let x = min(right - width, max(left, (base.midX * scale - width / 2).rounded()))
        let y = min(top - height, max(bottom, (base.midY * scale - height / 2).rounded()))
        return CGRect(x: x / scale, y: y / scale, width: width / scale, height: height / scale)
    }
}

private extension CGRect {
    var isFiniteRectangle: Bool {
        !isNull && !isInfinite && !isEmpty &&
        minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
    }
}
