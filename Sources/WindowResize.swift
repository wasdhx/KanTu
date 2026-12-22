import AppKit

// Extend AppKit's external resize area just inside the image. A drag that
// starts in this band belongs to the frame, even in immersion mode.
enum WindowEdge: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight, left, right, bottom, top

    func area(in size: CGSize) -> CGRect {
        let c: CGFloat = 15, e: CGFloat = 6
        let w = size.width, h = size.height
        switch self {
        case .topLeft:     return CGRect(x: 0, y: h-c, width: c, height: c)
        case .topRight:    return CGRect(x: w-c, y: h-c, width: c, height: c)
        case .bottomLeft:  return CGRect(x: 0, y: 0, width: c, height: c)
        case .bottomRight: return CGRect(x: w-c, y: 0, width: c, height: c)
        case .left:        return CGRect(x: 0, y: c, width: e, height: h-2*c)
        case .right:       return CGRect(x: w-e, y: c, width: e, height: h-2*c)
        case .bottom:      return CGRect(x: c, y: 0, width: w-2*c, height: e)
        case .top:         return CGRect(x: c, y: h-e, width: w-2*c, height: e)
        }
    }

    @MainActor var cursor: NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition
            switch self {
            case .topLeft: position = .topLeft
            case .topRight: position = .topRight
            case .bottomLeft: position = .bottomLeft
            case .bottomRight: position = .bottomRight
            case .left: position = .left
            case .right: position = .right
            case .top: position = .top
            case .bottom: position = .bottom
            }
            return .frameResize(position: position, directions: .all)
        }
        return self == .top || self == .bottom ? .resizeUpDown : .resizeLeftRight
    }
}

struct WindowResizeDrag {
    let edge: WindowEdge
    let start: CGPoint
    let original: CGRect
    let screen: CGRect

    func frame(at location: CGPoint, minimum: CGSize) -> CGRect {
        let dx = (location.x - start.x).rounded(), dy = (location.y - start.y).rounded()
        var left = original.minX, right = original.maxX
        var bottom = original.minY, top = original.maxY
        switch edge {
        case .left, .topLeft, .bottomLeft:
            left = min(right - minimum.width, max(min(left, screen.minX), left + dx))
        case .right, .topRight, .bottomRight:
            right = max(left + minimum.width, min(max(right, screen.maxX), right + dx))
        default: break
        }
        switch edge {
        case .bottom, .bottomLeft, .bottomRight:
            bottom = min(top - minimum.height, max(min(bottom, screen.minY), bottom + dy))
        case .top, .topLeft, .topRight:
            top = max(bottom + minimum.height, min(max(top, screen.maxY), top + dy))
        default: break
        }
        return CGRect(x: left, y: bottom, width: right-left, height: top-bottom)
    }
}
