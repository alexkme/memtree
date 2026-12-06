import AppKit

public enum WatchColorDisc {
    /// 12 pt. Template is off so the fill stays colored in light and dark menus.
    public static let pointSize: CGFloat = 12

    /// The treemap watch fill. Nil for None and unknown ids.
    public static func fill(for id: String) -> TreemapRGB? {
        GroupWatchPreset.color(for: id)
    }

    public static func image(for id: String) -> NSImage {
        let fill = Self.fill(for: id)
        let side = pointSize
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let bounds = rect.insetBy(dx: 1.25, dy: 1.25)
            let path = NSBezierPath(ovalIn: bounds)
            if let fill {
                NSColor(srgbRed: fill.r, green: fill.g, blue: fill.b, alpha: 1).setFill()
                path.fill()
            } else {
                NSColor.labelColor.withAlphaComponent(0.72).setStroke()
                path.lineWidth = 1.15
                path.stroke()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
