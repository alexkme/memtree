import Foundation

public struct TreemapRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var area: Double { width * height }
}

public struct LaidOutTile: Equatable, Sendable {
    public var id: String
    public var rect: TreemapRect

    public init(id: String, rect: TreemapRect) {
        self.id = id
        self.rect = rect
    }
}

public enum Squarify {
    public static func layout(
        values: [(id: String, value: Double)],
        in bounds: TreemapRect
    ) -> [LaidOutTile] {
        let items = values.filter { $0.value > 0 }
        let total = items.reduce(0.0) { $0 + $1.value }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        let scale = bounds.area / total
        var remaining = items.map { (id: $0.id, value: $0.value * scale) }
        var rect = bounds
        var output: [LaidOutTile] = []
        while !remaining.isEmpty {
            let side = min(rect.width, rect.height)
            var row: [(id: String, value: Double)] = []
            var best = Double.greatestFiniteMagnitude
            for item in remaining {
                let trial = row + [item]
                let score = worst(trial, side: side)
                if row.isEmpty || score <= best {
                    row = trial
                    best = score
                } else {
                    break
                }
            }
            output.append(contentsOf: place(row, in: &rect))
            remaining.removeFirst(row.count)
        }
        return output
    }

    private static func worst(_ row: [(id: String, value: Double)], side: Double) -> Double {
        let sum = row.reduce(0.0) { $0 + $1.value }
        guard sum > 0, side > 0, let maxValue = row.map(\.value).max(), let minValue = row.map(\.value).min(), minValue > 0 else {
            return .greatestFiniteMagnitude
        }
        let sideSquared = side * side
        return max((sideSquared * maxValue) / (sum * sum), (sum * sum) / (sideSquared * minValue))
    }

    private static func place(
        _ row: [(id: String, value: Double)],
        in rect: inout TreemapRect
    ) -> [LaidOutTile] {
        let sum = row.reduce(0.0) { $0 + $1.value }
        guard sum > 0 else { return [] }
        var tiles: [LaidOutTile] = []
        if rect.width >= rect.height {
            let width = sum / max(rect.height, 0.0001)
            var top = rect.y + rect.height
            for item in row {
                let height = item.value / max(width, 0.0001)
                top -= height
                tiles.append(LaidOutTile(id: item.id, rect: TreemapRect(x: rect.x, y: top, width: width, height: height)))
            }
            rect.x += width
            rect.width = max(0, rect.width - width)
        } else {
            let height = sum / max(rect.width, 0.0001)
            let y = rect.y + rect.height - height
            var x = rect.x
            for item in row {
                let width = item.value / max(height, 0.0001)
                tiles.append(LaidOutTile(id: item.id, rect: TreemapRect(x: x, y: y, width: width, height: height)))
                x += width
            }
            rect.height = max(0, rect.height - height)
        }
        return tiles
    }
}
