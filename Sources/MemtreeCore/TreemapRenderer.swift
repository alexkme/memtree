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
        switch category {
        case .browser: return (0.90, 0.45, 0.18)
        case .developer: return (0.42, 0.36, 0.78)
        case .vm: return (0.12, 0.55, 0.58)
        case .system: return (0.42, 0.45, 0.48)
        case .app: return (0.22, 0.45, 0.78)
        case .other: return (0.55, 0.48, 0.40)
        }
    }

    public static func draw(
        _ tiles: [DrawTile],
        in context: CGContext,
        canvas: CGSize,
        dark: Bool,
        labels: Bool = true,
        bottomCornerRadius: CGFloat = 0
    ) {
        draw(
            tiles.map { TreemapFrame(tile: $0, opacity: 1) },
            in: context,
            canvas: canvas,
            dark: dark,
            labels: labels,
            bottomCornerRadius: bottomCornerRadius
        )
    }

    public static func draw(
        _ frames: [TreemapFrame],
        in context: CGContext,
        canvas: CGSize,
        dark: Bool,
        labels: Bool,
        bottomCornerRadius: CGFloat = 0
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
            context.setAlpha(CGFloat(min(1, max(0, frame.opacity))))
            let rgb = color(for: tile.category)
            context.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            context.fill(rect.insetBy(dx: 1, dy: 1))
            if labels {
                drawLabels(tile, in: rect, context: context)
            }
            context.restoreGState()
        }
        if clipsBottom {
            context.restoreGState()
        }
    }

    /// Square top, rounded bottom, so the arc matches the window's bottom corners.
    static func bottomRoundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let limit = min(rect.width, rect.height) / 2
        let curve = min(max(0, radius), limit)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + curve))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.minY),
            tangent2End: CGPoint(x: rect.minX + curve, y: rect.minY),
            radius: curve
        )
        path.addLine(to: CGPoint(x: rect.maxX - curve, y: rect.minY))
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
            tangent2End: CGPoint(x: rect.maxX, y: rect.minY + curve),
            radius: curve
        )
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

    private static func drawLabels(_ tile: DrawTile, in rect: CGRect, context: CGContext) {
        let padX: CGFloat = 5
        let padY: CGFloat = 4
        let availableWidth = rect.width - padX * 2
        let textHeight = rect.height - padY * 2
        guard availableWidth >= 16, textHeight >= 11 else { return }
        let nameSize: CGFloat = availableWidth >= 120 ? 12 : 11
        let valueSize = nameSize - 1
        guard let name = tileTitle(tile, size: nameSize, width: availableWidth) else { return }
        let textColor: CGColor = tile.category == .other || tile.category == .system
            ? CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
            : CGColor(gray: 1, alpha: 1)
        let nameLine = line(name, size: nameSize, color: textColor)
        var nameAscent: CGFloat = 0
        var nameDescent: CGFloat = 0
        CTLineGetTypographicBounds(nameLine, &nameAscent, &nameDescent, nil)
        let nameBlock = nameAscent + nameDescent
        let showValue = textWidth(tile.valueText, size: valueSize) <= availableWidth
        var valueAscent: CGFloat = 0
        var valueDescent: CGFloat = 0
        let valueLine = showValue ? line(tile.valueText, size: valueSize, color: textColor) : nil
        if let valueLine {
            CTLineGetTypographicBounds(valueLine, &valueAscent, &valueDescent, nil)
        }
        let valueBlock = valueLine == nil ? 0 : valueAscent + valueDescent + 1
        guard nameBlock <= textHeight else { return }
        let includeValue = valueLine != nil && nameBlock + valueBlock <= textHeight
        context.saveGState()
        context.clip(to: rect.insetBy(dx: 1, dy: 1))
        context.textMatrix = .identity
        var baseline = rect.maxY - padY - nameAscent
        context.textPosition = CGPoint(x: rect.minX + padX, y: baseline)
        CTLineDraw(nameLine, context)
        if includeValue, let valueLine {
            baseline -= nameDescent + 1 + valueAscent
            context.textPosition = CGPoint(x: rect.minX + padX, y: baseline)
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
