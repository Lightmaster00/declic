import CoreGraphics

/// Pure geometry for selections with a locked aspect ratio (width / height).
/// Coordinates are in points, origin at the bottom left (AppKit).
enum SelectionGeometry {
    /// Rectangle drawn from `anchor` towards `point`, with the given ratio.
    /// The larger of the two spans wins; the result never leaves `bounds`.
    static func constrained(anchor a: CGPoint, to p: CGPoint, ratio: CGFloat, in bounds: CGRect) -> CGRect {
        guard ratio > 0 else { return .zero }
        let dx = p.x - a.x
        let dy = p.y - a.y
        var w = abs(dx)
        var h = abs(dy)
        if h == 0 || w / h > ratio { h = w / ratio } else { w = h * ratio }

        // Room available from the anchor, in the drag direction.
        let roomX = dx < 0 ? a.x - bounds.minX : bounds.maxX - a.x
        let roomY = dy < 0 ? a.y - bounds.minY : bounds.maxY - a.y
        var k: CGFloat = 1
        if w > 0 { k = min(k, max(roomX, 0) / w) }
        if h > 0 { k = min(k, max(roomY, 0) / h) }
        w *= k
        h *= k
        return CGRect(x: dx < 0 ? a.x - w : a.x,
                      y: dy < 0 ? a.y - h : a.y,
                      width: w, height: h)
    }

    /// Resizes `r` by dragging one of its 8 handles to `p`, keeping the ratio.
    /// Handles: 0 bottom-left, 1 bottom, 2 bottom-right, 3 right,
    /// 4 top-right, 5 top, 6 top-left, 7 left.
    static func resized(_ r: CGRect, handle: Int, to p: CGPoint, ratio: CGFloat, in bounds: CGRect) -> CGRect {
        guard ratio > 0 else { return r }
        switch handle {
        case 0: return constrained(anchor: CGPoint(x: r.maxX, y: r.maxY), to: p, ratio: ratio, in: bounds)
        case 2: return constrained(anchor: CGPoint(x: r.minX, y: r.maxY), to: p, ratio: ratio, in: bounds)
        case 4: return constrained(anchor: CGPoint(x: r.minX, y: r.minY), to: p, ratio: ratio, in: bounds)
        case 6: return constrained(anchor: CGPoint(x: r.maxX, y: r.minY), to: p, ratio: ratio, in: bounds)
        default:
            // Edge handle: that edge follows the mouse, the other axis grows around the centre.
            var w = r.width
            var h = r.height
            switch handle {
            case 1: h = max(r.maxY - p.y, 1); w = h * ratio
            case 5: h = max(p.y - r.minY, 1); w = h * ratio
            case 3: w = max(p.x - r.minX, 1); h = w / ratio
            default: w = max(r.maxX - p.x, 1); h = w / ratio
            }
            let size = fit(CGSize(width: w, height: h), in: bounds.size)
            var origin = CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2)
            switch handle {
            case 1: origin.y = r.maxY - size.height
            case 5: origin.y = r.minY
            case 3: origin.x = r.minX
            default: origin.x = r.maxX - size.width
            }
            return clampOrigin(CGRect(origin: origin, size: size), in: bounds)
        }
    }

    /// Scales `size` down (keeping its proportions) until it fits in `container`.
    static func fit(_ size: CGSize, in container: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return size }
        let k = min(1, container.width / size.width, container.height / size.height)
        return CGSize(width: size.width * k, height: size.height * k)
    }

    /// Rectangle of `size` centred on `center`, moved back inside `bounds` if needed.
    static func centered(size: CGSize, on center: CGPoint, in bounds: CGRect) -> CGRect {
        let s = fit(size, in: bounds.size)
        return clampOrigin(CGRect(x: center.x - s.width / 2, y: center.y - s.height / 2,
                                  width: s.width, height: s.height), in: bounds)
    }

    /// Moves `r` (without resizing it) so it lies inside `bounds`.
    static func clampOrigin(_ r: CGRect, in bounds: CGRect) -> CGRect {
        var o = r.origin
        o.x = min(max(o.x, bounds.minX), bounds.maxX - r.width)
        o.y = min(max(o.y, bounds.minY), bounds.maxY - r.height)
        return CGRect(origin: o, size: r.size)
    }
}
