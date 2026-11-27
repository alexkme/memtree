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

    public init(
        id: String,
        name: String,
        valueText: String,
        category: ProcessCategory,
        isOther: Bool,
        rect: TreemapRect
    ) {
        self.id = id
        self.name = name
        self.valueText = valueText
        self.category = category
        self.isOther = isOther
        self.rect = rect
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
        dark: Bool
    ) {
        let background: (CGFloat, CGFloat, CGFloat) = dark ? (0.11, 0.11, 0.12) : (0.96, 0.96, 0.95)
        context.setFillColor(red: background.0, green: background.1, blue: background.2, alpha: 1)
        context.fill(CGRect(origin: .zero, size: canvas))
        for tile in tiles {
            let rect = CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height)
            guard rect.width > 1, rect.height > 1 else { continue }
            let rgb = color(for: tile.category)
            context.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            context.fill(rect.insetBy(dx: 1, dy: 1))
            drawLabels(tile, in: rect, context: context)
        }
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
        in bounds: TreemapRect
    ) -> [DrawTile] {
        let layout = Squarify.layout(
            values: page.map { (id: $0.id, value: $0.value) },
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
                rect: tile.rect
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

    private static func drawLabels(_ tile: DrawTile, in rect: CGRect, context: CGContext) {
        guard rect.width > 36, rect.height > 16 else { return }
        let textColor: CGColor = tile.category == .other || tile.category == .system
            ? CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
            : CGColor(gray: 1, alpha: 1)
        context.saveGState()
        context.clip(to: rect.insetBy(dx: 4, dy: 3))
        let nameLine = line(tile.name, size: 12, color: textColor, width: rect.width - 10)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: rect.minX + 6, y: rect.maxY - 16)
        CTLineDraw(nameLine, context)
        if rect.height > 34, rect.width > 64 {
            let valueLine = line(tile.valueText, size: 11, color: textColor, width: rect.width - 10)
            context.textPosition = CGPoint(x: rect.minX + 6, y: rect.maxY - 32)
            CTLineDraw(valueLine, context)
        }
        context.restoreGState()
    }

    private static func line(_ text: String, size: CGFloat, color: CGColor, width: CGFloat) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        let attributed = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)
        let full = CTLineCreateWithAttributedString(attributed!)
        return CTLineCreateTruncatedLine(full, Double(width), .end, nil) ?? full
    }
}

public enum TreemapRenderError: Error {
    case context
    case destination
}
