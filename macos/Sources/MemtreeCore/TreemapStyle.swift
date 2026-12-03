import Foundation

public struct TreemapRGB: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }
}

public struct TreemapPalette: Equatable, Sendable {
    public var id: String
    public var title: String
    public var browser: TreemapRGB
    public var developer: TreemapRGB
    public var vm: TreemapRGB
    public var app: TreemapRGB
    public var system: TreemapRGB
    public var other: TreemapRGB
    public var distinct: [TreemapRGB]

    public init(
        id: String,
        title: String,
        browser: TreemapRGB,
        developer: TreemapRGB,
        vm: TreemapRGB,
        app: TreemapRGB,
        system: TreemapRGB,
        other: TreemapRGB,
        distinct: [TreemapRGB]
    ) {
        self.id = id
        self.title = title
        self.browser = browser
        self.developer = developer
        self.vm = vm
        self.app = app
        self.system = system
        self.other = other
        self.distinct = distinct
    }

    public func color(for category: ProcessCategory) -> TreemapRGB {
        switch category {
        case .browser: return browser
        case .developer: return developer
        case .vm: return vm
        case .app: return app
        case .system: return system
        case .other: return other
        }
    }

    public var swatches: [TreemapRGB] {
        [browser, developer, vm, app, system, other] + distinct
    }

    public static let current = TreemapPalette(
        id: "current",
        title: "Current",
        browser: TreemapRGB(r: 0.90, g: 0.45, b: 0.18),
        developer: TreemapRGB(r: 0.42, g: 0.36, b: 0.78),
        vm: TreemapRGB(r: 0.12, g: 0.55, b: 0.58),
        app: TreemapRGB(r: 0.22, g: 0.45, b: 0.78),
        system: TreemapRGB(r: 0.42, g: 0.45, b: 0.48),
        other: TreemapRGB(r: 0.55, g: 0.48, b: 0.40),
        distinct: [
            TreemapRGB(r: 0.86, g: 0.22, b: 0.24),
            TreemapRGB(r: 0.16, g: 0.62, b: 0.32),
            TreemapRGB(r: 0.18, g: 0.40, b: 0.86),
            TreemapRGB(r: 0.52, g: 0.28, b: 0.78),
            TreemapRGB(r: 0.84, g: 0.32, b: 0.58),
            TreemapRGB(r: 0.05, g: 0.62, b: 0.70),
            TreemapRGB(r: 0.55, g: 0.32, b: 0.12),
            TreemapRGB(r: 0.15, g: 0.75, b: 0.25),
            TreemapRGB(r: 0.00, g: 0.45, b: 0.55),
            TreemapRGB(r: 0.93, g: 0.28, b: 0.08)
        ]
    )

    public static let pastel = TreemapPalette(
        id: "pastel",
        title: "Pastel",
        browser: TreemapRGB(r: 0.96, g: 0.78, b: 0.64),
        developer: TreemapRGB(r: 0.78, g: 0.74, b: 0.94),
        vm: TreemapRGB(r: 0.68, g: 0.88, b: 0.86),
        app: TreemapRGB(r: 0.74, g: 0.84, b: 0.96),
        system: TreemapRGB(r: 0.82, g: 0.84, b: 0.86),
        other: TreemapRGB(r: 0.90, g: 0.84, b: 0.72),
        distinct: [
            TreemapRGB(r: 0.96, g: 0.78, b: 0.64),
            TreemapRGB(r: 0.78, g: 0.74, b: 0.94),
            TreemapRGB(r: 0.68, g: 0.88, b: 0.86),
            TreemapRGB(r: 0.74, g: 0.84, b: 0.96),
            TreemapRGB(r: 0.82, g: 0.84, b: 0.86),
            TreemapRGB(r: 0.90, g: 0.84, b: 0.72),
            TreemapRGB(r: 0.98, g: 0.82, b: 0.86),
            TreemapRGB(r: 0.80, g: 0.92, b: 0.76),
            TreemapRGB(r: 0.96, g: 0.90, b: 0.62),
            TreemapRGB(r: 0.78, g: 0.86, b: 0.98)
        ]
    )

    public static let vivid = TreemapPalette(
        id: "vivid",
        title: "Vivid",
        browser: TreemapRGB(r: 0.93, g: 0.28, b: 0.08),
        developer: TreemapRGB(r: 0.48, g: 0.18, b: 0.92),
        vm: TreemapRGB(r: 0.00, g: 0.72, b: 0.62),
        app: TreemapRGB(r: 0.10, g: 0.38, b: 0.95),
        system: TreemapRGB(r: 0.35, g: 0.38, b: 0.42),
        other: TreemapRGB(r: 0.55, g: 0.32, b: 0.12),
        distinct: [
            TreemapRGB(r: 0.93, g: 0.28, b: 0.08),
            TreemapRGB(r: 0.48, g: 0.18, b: 0.92),
            TreemapRGB(r: 0.00, g: 0.72, b: 0.62),
            TreemapRGB(r: 0.10, g: 0.38, b: 0.95),
            TreemapRGB(r: 0.35, g: 0.38, b: 0.42),
            TreemapRGB(r: 0.55, g: 0.32, b: 0.12),
            TreemapRGB(r: 1.00, g: 0.18, b: 0.35),
            TreemapRGB(r: 0.00, g: 0.55, b: 0.95),
            TreemapRGB(r: 0.62, g: 0.00, b: 0.72),
            TreemapRGB(r: 0.15, g: 0.75, b: 0.25)
        ]
    )

    /// Okabe–Ito, stored to three decimals. System is sky blue so the tile is not black on a dark canvas.
    public static let cvd = TreemapPalette(
        id: "cvd",
        title: "CVD",
        browser: TreemapRGB(r: 0.835, g: 0.369, b: 0.000),
        developer: TreemapRGB(r: 0.800, g: 0.475, b: 0.655),
        vm: TreemapRGB(r: 0.000, g: 0.620, b: 0.451),
        app: TreemapRGB(r: 0.000, g: 0.447, b: 0.698),
        system: TreemapRGB(r: 0.337, g: 0.706, b: 0.914),
        other: TreemapRGB(r: 0.941, g: 0.894, b: 0.259),
        distinct: [
            TreemapRGB(r: 0.902, g: 0.624, b: 0.000),
            TreemapRGB(r: 0.337, g: 0.706, b: 0.914),
            TreemapRGB(r: 0.000, g: 0.620, b: 0.451),
            TreemapRGB(r: 0.941, g: 0.894, b: 0.259),
            TreemapRGB(r: 0.000, g: 0.447, b: 0.698),
            TreemapRGB(r: 0.835, g: 0.369, b: 0.000),
            TreemapRGB(r: 0.800, g: 0.475, b: 0.655),
            TreemapRGB(r: 0.000, g: 0.000, b: 0.000)
        ]
    )

    public static let mono = TreemapPalette(
        id: "mono",
        title: "Mono",
        browser: TreemapRGB(r: 0.25, g: 0.32, b: 0.48),
        developer: TreemapRGB(r: 0.32, g: 0.40, b: 0.55),
        vm: TreemapRGB(r: 0.58, g: 0.66, b: 0.78),
        app: TreemapRGB(r: 0.22, g: 0.28, b: 0.42),
        system: TreemapRGB(r: 0.48, g: 0.56, b: 0.70),
        other: TreemapRGB(r: 0.70, g: 0.76, b: 0.84),
        distinct: [
            TreemapRGB(r: 0.25, g: 0.32, b: 0.48),
            TreemapRGB(r: 0.32, g: 0.40, b: 0.55),
            TreemapRGB(r: 0.22, g: 0.28, b: 0.42),
            TreemapRGB(r: 0.58, g: 0.66, b: 0.78),
            TreemapRGB(r: 0.36, g: 0.44, b: 0.58),
            TreemapRGB(r: 0.48, g: 0.56, b: 0.70),
            TreemapRGB(r: 0.28, g: 0.36, b: 0.52),
            TreemapRGB(r: 0.70, g: 0.76, b: 0.84),
            TreemapRGB(r: 0.20, g: 0.27, b: 0.40),
            TreemapRGB(r: 0.38, g: 0.46, b: 0.60)
        ]
    )

    public static let dark = TreemapPalette(
        id: "dark",
        title: "Dark",
        browser: TreemapRGB(r: 0.95, g: 0.62, b: 0.28),
        developer: TreemapRGB(r: 0.62, g: 0.52, b: 0.98),
        vm: TreemapRGB(r: 0.28, g: 0.82, b: 0.74),
        app: TreemapRGB(r: 0.40, g: 0.66, b: 0.98),
        system: TreemapRGB(r: 0.78, g: 0.80, b: 0.84),
        other: TreemapRGB(r: 0.98, g: 0.72, b: 0.42),
        distinct: [
            TreemapRGB(r: 0.95, g: 0.62, b: 0.28),
            TreemapRGB(r: 0.62, g: 0.52, b: 0.98),
            TreemapRGB(r: 0.28, g: 0.82, b: 0.74),
            TreemapRGB(r: 0.40, g: 0.66, b: 0.98),
            TreemapRGB(r: 0.78, g: 0.80, b: 0.84),
            TreemapRGB(r: 0.98, g: 0.72, b: 0.42),
            TreemapRGB(r: 0.98, g: 0.45, b: 0.55),
            TreemapRGB(r: 0.45, g: 0.88, b: 0.48),
            TreemapRGB(r: 0.98, g: 0.84, b: 0.35),
            TreemapRGB(r: 0.55, g: 0.78, b: 0.98)
        ]
    )

    public static let shipped: [TreemapPalette] = [current, pastel, vivid, cvd, mono, dark]

    public static func resolved(_ id: String) -> TreemapPalette {
        shipped.first { $0.id == id } ?? current
    }
}

public enum TreemapColorMode: String, Equatable, Sendable {
    case category
    case distinct

    public static func resolved(_ raw: String) -> TreemapColorMode {
        raw == distinct.rawValue ? .distinct : .category
    }
}

public enum TreemapInk {
    public static let white = TreemapRGB(r: 1, g: 1, b: 1)
    public static let dark = TreemapRGB(r: 0.10, g: 0.10, b: 0.10)
    /// Shipped palettes other than Current. A flat gray sits on the saddle and fails this.
    public static let minimumContrast = 4.5
    /// Current keeps the 0.1.2 colors, whose worst chosen ink is just under 4.5.
    public static let minimumCurrentContrast = 4.2
    public static let droppedGray = TreemapRGB(r: 0.48, g: 0.48, b: 0.48)

    public static func luminance(_ color: TreemapRGB) -> Double {
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
    }

    public static func contrast(_ fill: TreemapRGB, _ ink: TreemapRGB) -> Double {
        let left = luminance(fill)
        let right = luminance(ink)
        let lighter = max(left, right)
        let darker = min(left, right)
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static func bestContrast(_ fill: TreemapRGB) -> Double {
        max(contrast(fill, white), contrast(fill, dark))
    }

    public static func forFill(_ fill: TreemapRGB) -> TreemapRGB {
        contrast(fill, dark) >= contrast(fill, white) ? dark : white
    }

    public static func meets(_ fill: TreemapRGB, minimum: Double) -> Bool {
        bestContrast(fill) + 1e-9 >= minimum
    }
}

public enum TreemapDistinct {
    /// FNV-1a 32-bit over the UTF-8 bytes. No seed. The same bytes hash the same on Windows.
    public static func hash(_ id: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in id.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return hash
    }

    public static func index(id: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return Int(hash(id) % UInt32(count))
    }
}

public struct GroupWatchPreset: Equatable, Sendable {
    public var id: String
    public var label: String
    public var color: TreemapRGB

    public static let noneID = "none"
    public static let all: [GroupWatchPreset] = [
        GroupWatchPreset(id: "red", label: "Red", color: TreemapRGB(r: 0.86, g: 0.22, b: 0.24)),
        GroupWatchPreset(id: "orange", label: "Orange", color: TreemapRGB(r: 0.92, g: 0.48, b: 0.12)),
        GroupWatchPreset(id: "amber", label: "Amber", color: TreemapRGB(r: 0.86, g: 0.62, b: 0.08)),
        GroupWatchPreset(id: "green", label: "Green", color: TreemapRGB(r: 0.16, g: 0.62, b: 0.32)),
        GroupWatchPreset(id: "cyan", label: "Cyan", color: TreemapRGB(r: 0.05, g: 0.62, b: 0.70)),
        GroupWatchPreset(id: "blue", label: "Blue", color: TreemapRGB(r: 0.18, g: 0.40, b: 0.86)),
        GroupWatchPreset(id: "violet", label: "Violet", color: TreemapRGB(r: 0.52, g: 0.28, b: 0.78)),
        GroupWatchPreset(id: "pink", label: "Pink", color: TreemapRGB(r: 0.84, g: 0.32, b: 0.58))
    ]

    public static func color(for id: String) -> TreemapRGB? {
        guard id != noneID, !id.isEmpty else { return nil }
        return all.first { $0.id == id }?.color
    }

    public static func label(for id: String) -> String {
        if id == noneID || id.isEmpty { return "None" }
        return all.first { $0.id == id }?.label ?? id
    }
}

public enum WatchOutline: String, Equatable, Sendable {
    case none
    case stroke
    case thick

    public static func resolved(_ raw: String) -> WatchOutline {
        WatchOutline(rawValue: raw) ?? .none
    }

    public var lineWidth: Double {
        switch self {
        case .none: return 0
        case .stroke: return 2
        case .thick: return 4
        }
    }
}

public struct GroupWatch: Equatable, Sendable {
    public var id: String
    public var color: String
    public var outline: String
    public var name: String

    public init(id: String, color: String, outline: String, name: String) {
        self.id = id
        self.color = color
        self.outline = outline
        self.name = name
    }
}

public enum GroupWatchList {
    public static let limit = 8
    public static let fullMessage = "Watch list is full. Remove one in Settings, Treemap."

    public enum WriteResult: Equatable, Sendable {
        case added
        case updated
        case full
        case rejected
    }

    public static func upsert(
        _ list: inout [GroupWatch],
        id: String,
        name: String,
        color: String? = nil,
        outline: String? = nil
    ) -> WriteResult {
        if id.isEmpty || id == "other" { return .rejected }
        if let index = list.firstIndex(where: { $0.id == id }) {
            var item = list[index]
            if !name.isEmpty { item.name = name }
            if let color { item.color = color.isEmpty ? GroupWatchPreset.noneID : color }
            if let outline { item.outline = WatchOutline.resolved(outline).rawValue }
            list[index] = item
            return .updated
        }
        if list.count >= limit { return .full }
        list.append(GroupWatch(
            id: id,
            color: (color?.isEmpty == false) ? color! : GroupWatchPreset.noneID,
            outline: WatchOutline.resolved(outline ?? WatchOutline.stroke.rawValue).rawValue,
            name: name.isEmpty ? id : name
        ))
        return .added
    }

    public static func remove(_ list: inout [GroupWatch], id: String) -> Bool {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
        list.remove(at: index)
        return true
    }

    public static func encode(_ list: [GroupWatch]) -> [[String: String]] {
        list.map { ["id": $0.id, "color": $0.color, "outline": $0.outline, "name": $0.name] }
    }

    public static func decode(_ raw: Any?) -> [GroupWatch] {
        let rows: [Any]
        if let typed = raw as? [Any] {
            rows = typed
        } else {
            return []
        }
        return rows.compactMap { row in
            let dict = row as? [String: Any]
            guard let id = dict?["id"] as? String, !id.isEmpty else { return nil }
            let color = (dict?["color"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? GroupWatchPreset.noneID
            let outline = WatchOutline.resolved((dict?["outline"] as? String) ?? WatchOutline.none.rawValue).rawValue
            let name = (dict?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return GroupWatch(id: id, color: color, outline: outline, name: name)
        }
    }
}

public struct TreemapPaint: Equatable, Sendable {
    public var palette: TreemapPalette
    public var mode: TreemapColorMode
    public var watches: [GroupWatch]

    public init(palette: TreemapPalette = .current, mode: TreemapColorMode = .category, watches: [GroupWatch] = []) {
        self.palette = palette
        self.mode = mode
        self.watches = watches
    }

    public static let classic = TreemapPaint()

    public func watch(for id: String) -> GroupWatch? {
        watches.first { $0.id == id }
    }

    public func fill(category: ProcessCategory, isOther: Bool, id: String) -> TreemapRGB {
        TreemapFill.resolve(
            palette: palette,
            mode: mode,
            category: category,
            isOther: isOther,
            id: id,
            watchColor: watch(for: id)?.color
        )
    }

    public func outline(for id: String) -> WatchOutline {
        WatchOutline.resolved(watch(for: id)?.outline ?? WatchOutline.none.rawValue)
    }
}

public enum TreemapFill {
    public static func resolve(
        palette: TreemapPalette,
        mode: TreemapColorMode,
        category: ProcessCategory,
        isOther: Bool,
        id: String,
        watchColor: String?
    ) -> TreemapRGB {
        if let watchColor, let preset = GroupWatchPreset.color(for: watchColor) {
            return preset
        }
        if isOther || id == "other" {
            return palette.other
        }
        if mode == .distinct, !palette.distinct.isEmpty {
            return palette.distinct[TreemapDistinct.index(id: id, count: palette.distinct.count)]
        }
        return palette.color(for: category)
    }
}
