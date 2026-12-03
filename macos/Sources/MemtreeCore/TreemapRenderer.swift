import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct DrawTile: Equatable, Sendable {
    public var id: String
    public var name: String
    public var valueText: String
    public var category: ProcessCategory
    public var isOther: Bool
    public var rect: TreemapRect
    /// 1이면 칸 라벨과 호버에 개수를 붙이지 않는다.
    public var processCount: Int

    public init(
        id: String,
        name: String,
        valueText: String,
        category: ProcessCategory,
        isOther: Bool,
        rect: TreemapRect,
        processCount: Int = 1
    ) {
        self.id = id
        self.name = name
        self.valueText = valueText
        self.category = category
        self.isOther = isOther
        self.rect = rect
        self.processCount = processCount
    }
}

public enum TreemapScale {
    /// 1이면 면적이 값에 정비례한다. 0.85는 아주 약한 압축이라 큰 칸은 조금 줄고 작은 칸은 조금 커진다.
    public static let exponent = 0.85
    public static let minimumExponent = 0.5
    public static let maximumExponent = 1.0

    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return exponent }
        return min(maximumExponent, max(minimumExponent, value))
    }

    public static func areaWeight(_ value: Double, exponent: Double = TreemapScale.exponent) -> Double {
        guard value > 0 else { return 0 }
        return pow(value, clamped(exponent))
    }
}

public enum TreemapWindowTitle {
    public static func text(total: String, unreadable: Int) -> String {
        if unreadable > 0 {
            return "Total \(total) · \(unreadable) unreadable"
        }
        return "Total \(total)"
    }
}

public struct TreemapLabelPlan: Equatable, Sendable {
    public var title: String
    public var valueText: String
    public var nameSize: CGFloat
    public var showsValue: Bool
    public var opacity: Double

    public init(title: String, valueText: String, nameSize: CGFloat, showsValue: Bool, opacity: Double) {
        self.title = title
        self.valueText = valueText
        self.nameSize = nameSize
        self.showsValue = showsValue
        self.opacity = opacity
    }
}

/// Label text for a tile that is moving. The type size and the truncation are chosen once,
/// from the tighter of the two rectangles, so they do not change on the way.
public enum TreemapLabels {
    public static let padX: CGFloat = 5
    public static let padY: CGFloat = 4
    public static let minimumWidth: CGFloat = 16
    public static let minimumHeight: CGFloat = 11

    public static func shows(_ rect: TreemapRect) -> Bool {
        let content = contentSize(rect)
        return content.width >= minimumWidth && content.height >= minimumHeight
    }

    /// The smaller width and the smaller height, so text fitted to this box fits both rectangles.
    public static func tighter(_ a: TreemapRect, _ b: TreemapRect) -> TreemapRect {
        TreemapRect(x: 0, y: 0, width: min(a.width, b.width), height: min(a.height, b.height))
    }

    /// Full opacity while a label stays. Fade only when it appears or disappears.
    public static func opacity(fromVisible: Bool, toVisible: Bool, progress: Double) -> Double {
        let eased = TreemapMotion.easeOut(progress)
        switch (fromVisible, toVisible) {
        case (true, true):
            return 1
        case (false, false):
            return 0
        case (true, false):
            return 1 - eased
        case (false, true):
            return eased
        }
    }

    /// The number stays on the previous value until the transition finishes.
    public static func value(from: String?, to: String, progress: Double) -> String {
        if TreemapMotion.isFinished(progress) { return to }
        return from ?? to
    }

    public static func plan(
        name: String,
        processCount: Int,
        from: TreemapRect,
        to: TreemapRect,
        fromValue: String?,
        toValue: String,
        progress: Double
    ) -> TreemapLabelPlan? {
        let fromVisible = shows(from)
        let toVisible = shows(to)
        let opacity = opacity(fromVisible: fromVisible, toVisible: toVisible, progress: progress)
        guard opacity > 0.001 else { return nil }
        let basis: TreemapRect
        if fromVisible && toVisible {
            basis = tighter(from, to)
        } else if toVisible {
            basis = to
        } else {
            basis = from
        }
        let content = contentSize(basis)
        let nameSize: CGFloat = content.width >= 120 ? 12 : 11
        let probe = DrawTile(
            id: "",
            name: name,
            valueText: "",
            category: .app,
            isOther: false,
            rect: basis,
            processCount: processCount
        )
        guard let title = TreemapRenderer.tileTitle(probe, size: nameSize, width: content.width) else { return nil }
        let valueText = value(from: fromValue, to: toValue, progress: progress)
        let valueSize = nameSize - 1
        let showsValue = TreemapRenderer.valueFits(
            valueText,
            size: valueSize,
            width: content.width,
            nameSize: nameSize,
            textHeight: content.height
        )
        return TreemapLabelPlan(
            title: title,
            valueText: valueText,
            nameSize: nameSize,
            showsValue: showsValue,
            opacity: opacity
        )
    }

    private static func contentSize(_ rect: TreemapRect) -> (width: CGFloat, height: CGFloat) {
        (CGFloat(rect.width) - padX * 2, CGFloat(rect.height) - padY * 2)
    }
}

public enum TreemapTileEdges {
    public static let gap: CGFloat = 1
    /// An edge this close to the canvas counts as meeting the window.
    public static let touch: CGFloat = 0.75

    public struct Insets: Equatable, Sendable {
        public var left: CGFloat
        public var top: CGFloat
        public var right: CGFloat
        public var bottom: CGFloat

        public init(left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }
    }

    /// Left, right, and bottom edges that meet the window are flush. The top keeps the gap,
    /// and so does every edge shared with another tile.
    public static func insets(tile: TreemapRect, canvasWidth: CGFloat, canvasHeight: CGFloat) -> Insets {
        Insets(
            left: CGFloat(tile.x) <= touch ? 0 : gap,
            top: gap,
            right: CGFloat(tile.x + tile.width) >= canvasWidth - touch ? 0 : gap,
            bottom: CGFloat(tile.y) <= touch ? 0 : gap
        )
    }

    public static func paintRect(tile: CGRect, canvas: CGSize) -> CGRect {
        let edge = insets(
            tile: TreemapRect(x: tile.minX, y: tile.minY, width: tile.width, height: tile.height),
            canvasWidth: canvas.width,
            canvasHeight: canvas.height
        )
        return CGRect(
            x: tile.minX + edge.left,
            y: tile.minY + edge.bottom,
            width: max(0, tile.width - edge.left - edge.right),
            height: max(0, tile.height - edge.bottom - edge.top)
        )
    }
}

public enum TreemapHighlight {
    public static let lineWidth: CGFloat = 3

    public struct Shape: Equatable, Sendable {
        public var rect: CGRect
        public var bottomLeft: CGFloat
        public var bottomRight: CGFloat

        public init(rect: CGRect, bottomLeft: CGFloat, bottomRight: CGFloat) {
            self.rect = rect
            self.bottomLeft = bottomLeft
            self.bottomRight = bottomRight
        }
    }

    /// The path is inset by half the stroke, so a centered stroke stays inside the tile.
    /// A tile in a bottom window corner uses that corner's curve, tightened by the same inset.
    public static func shape(tile: CGRect, canvas: CGSize, cornerRadius: CGFloat) -> Shape? {
        let inset = lineWidth / 2
        let rect = tile.insetBy(dx: inset, dy: inset)
        guard rect.width > 1, rect.height > 1 else { return nil }
        let onLeft = tile.minX <= TreemapTileEdges.touch
        let onRight = tile.maxX >= canvas.width - TreemapTileEdges.touch
        let onBottom = tile.minY <= TreemapTileEdges.touch
        let radius = max(0, cornerRadius - inset)
        return Shape(
            rect: rect,
            bottomLeft: onLeft && onBottom ? radius : 0,
            bottomRight: onRight && onBottom ? radius : 0
        )
    }
}

/// Fits a circular corner to the window's own alpha contour, instead of a private radius key.
public enum CornerCurve {
    /// Titled windows on macOS 26 measure 16pt when a live sample is not available.
    public static let fallbackRadius: Double = 16

    /// `crossings[x]` is how far inward the corner stays clear before alpha passes one half.
    /// A square corner (no clearance) returns nil so the caller can use `fallbackRadius`.
    public static func radius(crossings: [Int]) -> Double? {
        guard crossings.count >= 8, let first = crossings.first, first >= 4 else { return nil }
        var bestRadius = 0.0
        var bestError = Double.greatestFiniteMagnitude
        var candidate = 8.0
        while candidate <= 40 {
            let count = min(crossings.count, Int(candidate) + 2)
            var error = 0.0
            for x in 0..<count {
                error += abs(Double(crossings[x]) - clearance(x: x, radius: candidate))
            }
            error /= Double(count)
            if error < bestError {
                bestError = error
                bestRadius = candidate
            }
            candidate += 0.5
        }
        guard bestError < 1.5 else { return nil }
        return bestRadius
    }

    static func clearance(x: Int, radius: Double) -> Double {
        let dx = radius - Double(x)
        guard dx > 0 else { return 0 }
        let inside = radius * radius - dx * dx
        guard inside > 0 else { return radius }
        return radius - inside.squareRoot()
    }

    /// Byte index of alpha in a 32-bit pixel. Little-endian premultiplied-first (macOS window captures) is the last byte.
    public static func alphaByteIndex(bitmapInfo: UInt32, bytesPerPixel: Int) -> Int {
        let alpha = bitmapInfo & 0x1F
        let order = bitmapInfo & 0x7000
        let little = order == 0x2000 || order == 0
        let alphaIsFirst = alpha == 2 || alpha == 4 || alpha == 7
        let firstInMemory = little ? max(0, bytesPerPixel - 1) : 0
        let lastInMemory = little ? 0 : max(0, bytesPerPixel - 1)
        return alphaIsFirst ? firstInMemory : lastInMemory
    }

}

public enum TreemapCorners {
    /// The treemap's bottom corners share a center with the window: the radius shrinks by the inset.
    public static func bottomRadius(windowRadius: Double, margin: Double) -> Double {
        let radius = windowRadius.isFinite ? max(0, windowRadius) : 0
        let inset = margin.isFinite ? max(0, margin) : 0
        return max(0, radius - inset)
    }
}

public enum TreemapRenderer {
    public static let pngSize = CGSize(width: 800, height: 560)

    public static func color(for category: ProcessCategory) -> (CGFloat, CGFloat, CGFloat) {
        let rgb = TreemapPalette.current.color(for: category)
        return (rgb.r, rgb.g, rgb.b)
    }

    public static func draw(
        _ tiles: [DrawTile],
        in context: CGContext,
        canvas: CGSize,
        dark: Bool,
        labels: Bool = true,
        bottomCornerRadius: CGFloat = 0,
        style: TreemapPaint = .classic
    ) {
        draw(
            tiles.map { TreemapFrame(tile: $0, opacity: 1) },
            in: context,
            canvas: canvas,
            dark: dark,
            labels: labels,
            bottomCornerRadius: bottomCornerRadius,
            style: style
        )
    }

    public static func draw(
        _ frames: [TreemapFrame],
        in context: CGContext,
        canvas: CGSize,
        dark: Bool,
        labels: Bool,
        bottomCornerRadius: CGFloat = 0,
        style: TreemapPaint = .classic
    ) {
        let clipsBottom = bottomCornerRadius > 0.5
        if clipsBottom {
            context.saveGState()
            context.addPath(bottomRoundedPath(CGRect(origin: .zero, size: canvas), radius: bottomCornerRadius))
            context.clip()
        }
        let background: (CGFloat, CGFloat, CGFloat) = dark ? (0.11, 0.11, 0.12) : (0.96, 0.96, 0.95)
        context.setFillColor(red: background.0, green: background.1, blue: background.2, alpha: 1)
        context.fill(CGRect(origin: .zero, size: canvas))
        for frame in frames where frame.opacity > 0.001 {
            let tile = frame.tile
            let rect = CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height)
            guard rect.width > 1, rect.height > 1 else { continue }
            context.saveGState()
            let tileAlpha = CGFloat(min(1, max(0, frame.opacity)))
            context.setAlpha(tileAlpha)
            let rgb = style.fill(category: tile.category, isOther: tile.isOther, id: tile.id)
            context.setFillColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
            let paintRect = TreemapTileEdges.paintRect(tile: rect, canvas: canvas)
            guard paintRect.width > 0.5, paintRect.height > 0.5 else {
                context.restoreGState()
                continue
            }
            context.fill(paintRect)
            if labels {
                if frame.usesPreparedLabel {
                    if let plan = frame.label {
                        context.setAlpha(tileAlpha * CGFloat(min(1, max(0, plan.opacity))))
                        draw(plan, fill: rgb, in: rect, clip: paintRect, context: context)
                    }
                } else {
                    drawLabels(tile, fill: rgb, in: rect, clip: paintRect, context: context)
                }
            }
            let outline = style.outline(for: tile.id)
            if outline.lineWidth > 0 {
                let ink = TreemapInk.forFill(rgb)
                context.setAlpha(tileAlpha)
                context.setStrokeColor(red: ink.r, green: ink.g, blue: ink.b, alpha: 1)
                context.setLineWidth(outline.lineWidth)
                context.stroke(paintRect.insetBy(dx: outline.lineWidth / 2, dy: outline.lineWidth / 2))
            }
            context.restoreGState()
        }
        if clipsBottom {
            context.restoreGState()
        }
    }

    /// Square top, rounded bottom, so the arc matches the window's bottom corners.
    static func bottomRoundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        cornerPath(rect, bottomLeft: radius, bottomRight: radius)
    }

    /// Selection and hover use this outside the canvas clip. One or both bottom corners can follow the window.
    public static func cornerPath(_ rect: CGRect, bottomLeft: CGFloat, bottomRight: CGFloat) -> CGPath {
        let limit = min(rect.width, rect.height) / 2
        let left = min(max(0, bottomLeft), limit)
        let right = min(max(0, bottomRight), limit)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + left))
        if left > 0.5 {
            path.addArc(
                tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                tangent2End: CGPoint(x: rect.minX + left, y: rect.minY),
                radius: left
            )
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX - right, y: rect.minY))
        if right > 0.5 {
            path.addArc(
                tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                tangent2End: CGPoint(x: rect.maxX, y: rect.minY + right),
                radius: right
            )
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    public static func writePNG(_ tiles: [DrawTile], to url: URL, dark: Bool = false) throws {
        let width = Int(pngSize.width)
        let height = Int(pngSize.height)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw TreemapRenderError.context
        }
        draw(tiles, in: context, canvas: pngSize, dark: dark)
        guard let image = context.makeImage() else { throw TreemapRenderError.context }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw TreemapRenderError.destination
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw TreemapRenderError.destination }
    }

    public static func tiles(
        page: [TreemapItem],
        mode: TreemapMode,
        in bounds: TreemapRect,
        exponent: Double = TreemapScale.exponent
    ) -> [DrawTile] {
        let layout = Squarify.layout(
            values: page.map { (id: $0.id, value: TreemapScale.areaWeight($0.value, exponent: exponent)) },
            in: bounds
        )
        let byID = Dictionary(page.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return layout.compactMap { tile in
            guard let item = byID[tile.id] else { return nil }
            return DrawTile(
                id: item.id,
                name: item.name,
                valueText: valueText(item, mode: mode),
                category: item.category,
                isOther: item.isOther,
                rect: tile.rect,
                processCount: item.childCount
            )
        }
    }

    public static func valueText(_ item: TreemapItem, mode: TreemapMode) -> String {
        switch mode {
        case .memory:
            return ByteFormat.string(UInt64(max(0, item.value)))
        case .cpu:
            return String(format: "%.1f%%", item.value)
        }
    }

    /// 여러 프로세스를 묶은 칸만 `name · N`을 쓴다. 그 문자열이 폭에 안 들어가면 개수를 빼고 이름만 맞춘다.
    static func tileTitle(_ tile: DrawTile, size: CGFloat, width: CGFloat) -> String? {
        if tile.processCount > 1 {
            let counted = "\(tile.name) · \(tile.processCount)"
            if textWidth(counted, size: size) <= width {
                return counted
            }
        }
        return fittingText(tile.name, size: size, width: width)
    }

    static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font]
        let attributed = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
        return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil))
    }

    /// The value line fits beside the name in the box the label was fitted to.
    static func valueFits(
        _ text: String,
        size: CGFloat,
        width: CGFloat,
        nameSize: CGFloat,
        textHeight: CGFloat
    ) -> Bool {
        guard textWidth(text, size: size) <= width else { return false }
        let nameBlock = lineHeight(size: nameSize)
        let valueBlock = lineHeight(size: size) + 1
        return nameBlock <= textHeight && nameBlock + valueBlock <= textHeight
    }

    private static func lineHeight(size: CGFloat) -> CGFloat {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line(" ", size: size, color: CGColor(gray: 0, alpha: 1)), &ascent, &descent, nil)
        return ascent + descent
    }

    /// 칸 안에 다 들어가면 그대로, 넘치면 말줄임. 한 글자도 못 넣으면 nil.
    static func fittingText(_ text: String, size: CGFloat, width: CGFloat) -> String? {
        guard width > 0, !text.isEmpty else { return nil }
        if textWidth(text, size: size) <= width { return text }
        let ellipsis = "…"
        guard width > textWidth(ellipsis, size: size) + 4 else { return nil }
        let chars = Array(text)
        var low = 1
        var high = chars.count - 1
        var best: String?
        while low <= high {
            let mid = (low + high) / 2
            let candidate = String(chars.prefix(mid)) + ellipsis
            if textWidth(candidate, size: size) <= width {
                best = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let best, best.count > 1 else { return nil }
        return best
    }

    private static func drawLabels(_ tile: DrawTile, fill: TreemapRGB, in rect: CGRect, clip: CGRect, context: CGContext) {
        guard let plan = TreemapLabels.plan(
            name: tile.name,
            processCount: tile.processCount,
            from: tile.rect,
            to: tile.rect,
            fromValue: tile.valueText,
            toValue: tile.valueText,
            progress: 1
        ) else { return }
        draw(plan, fill: fill, in: rect, clip: clip, context: context)
    }

    private static func draw(_ plan: TreemapLabelPlan, fill: TreemapRGB, in rect: CGRect, clip: CGRect, context: CGContext) {
        let ink = TreemapInk.forFill(fill)
        let textColor = CGColor(red: ink.r, green: ink.g, blue: ink.b, alpha: 1)
        let nameLine = line(plan.title, size: plan.nameSize, color: textColor)
        var nameAscent: CGFloat = 0
        var nameDescent: CGFloat = 0
        CTLineGetTypographicBounds(nameLine, &nameAscent, &nameDescent, nil)
        let valueSize = plan.nameSize - 1
        let valueLine = plan.showsValue ? line(plan.valueText, size: valueSize, color: textColor) : nil
        var valueAscent: CGFloat = 0
        if let valueLine {
            CTLineGetTypographicBounds(valueLine, &valueAscent, nil, nil)
        }
        context.saveGState()
        context.clip(to: clip)
        context.textMatrix = .identity
        var baseline = rect.maxY - TreemapLabels.padY - nameAscent
        context.textPosition = CGPoint(x: rect.minX + TreemapLabels.padX, y: baseline)
        CTLineDraw(nameLine, context)
        if let valueLine {
            baseline -= nameDescent + 1 + valueAscent
            context.textPosition = CGPoint(x: rect.minX + TreemapLabels.padX, y: baseline)
            CTLineDraw(valueLine, context)
        }
        context.restoreGState()
    }

    private static func line(_ text: String, size: CGFloat, color: CGColor) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        let attributed = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
        return CTLineCreateWithAttributedString(attributed)
    }
}

public enum TreemapHoverText {
    /// 단일 프로세스 칸에는 개수를 붙이지 않는다.
    public static func line(
        name: String,
        valueText: String,
        sharePercent: Int,
        subtitle: String?,
        processCount: Int,
        pid: Int32?
    ) -> String {
        var line = "\(name)  \(valueText) · \(sharePercent)% of total"
        if let subtitle, !subtitle.isEmpty {
            line += " · \(subtitle)"
        }
        if processCount > 1 {
            line += " · \(processCount) processes"
        }
        if let pid {
            line += " · PID \(pid)"
        }
        return line
    }
}

public enum TreemapRenderError: Error {
    case context
    case destination
}
