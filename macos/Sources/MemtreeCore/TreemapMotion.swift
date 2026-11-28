import Foundation

public struct TreemapFrame: Equatable, Sendable {
    public var tile: DrawTile
    public var opacity: Double
    /// When true, `label` is the text to draw. Nil means the tile has no label for this frame.
    public var usesPreparedLabel: Bool
    public var label: TreemapLabelPlan?

    public init(
        tile: DrawTile,
        opacity: Double,
        usesPreparedLabel: Bool = false,
        label: TreemapLabelPlan? = nil
    ) {
        self.tile = tile
        self.opacity = opacity
        self.usesPreparedLabel = usesPreparedLabel
        self.label = label
    }
}

/// Drill, back, and refresh transitions. Memory/CPU switches are not a kind.
public enum TreemapMotion {
    public static let duration: Double = 0.25

    public enum Kind: Equatable, Sendable {
        case drill
        case back
        case refresh
    }

    /// Cubic ease-out: `1 - (1 - t)^3`.
    public static func easeOut(_ t: Double) -> Double {
        let clamped = min(1, max(0, t))
        return 1 - pow(1 - clamped, 3)
    }

    public static func plays(enabled: Bool, reduceMotion: Bool, kind: Kind?) -> Bool {
        guard enabled, !reduceMotion, kind != nil else { return false }
        return true
    }

    public static func isFinished(_ progress: Double) -> Bool {
        progress >= 1
    }

    /// Movement smaller than a point is drawn in place. Burst refresh is once a second,
    /// and animating a sub-point shift reads as flicker.
    public static let motionThreshold: Double = 1

    /// Same ids with every edge moving by less than `motionThreshold` do not need a display link.
    public static func needsMotion(from previous: [DrawTile], to next: [DrawTile]) -> Bool {
        if previous.count != next.count { return true }
        let rects = Dictionary(previous.map { ($0.id, $0.rect) }, uniquingKeysWith: { first, _ in first })
        for tile in next {
            guard let rect = rects[tile.id] else { return true }
            if movement(from: rect, to: tile.rect) >= motionThreshold { return true }
        }
        return false
    }

    public static func movement(from: TreemapRect, to: TreemapRect) -> Double {
        max(
            abs(from.x - to.x),
            abs(from.y - to.y),
            abs(from.width - to.width),
            abs(from.height - to.height)
        )
    }

    public static func interpolate(_ start: TreemapRect, _ end: TreemapRect, _ t: Double) -> TreemapRect {
        let clamped = min(1, max(0, t))
        return TreemapRect(
            x: start.x + (end.x - start.x) * clamped,
            y: start.y + (end.y - start.y) * clamped,
            width: start.width + (end.width - start.width) * clamped,
            height: start.height + (end.height - start.height) * clamped
        )
    }

    /// `progress` is linear time from 0 to 1. Rectangles use ease-out.
    /// Matched tiles (same group id) move. Unmatched tiles fade.
    /// A drill grows new tiles out of `anchor`. Back shrinks leaving tiles into `anchor`.
    public static func frames(
        from previous: [DrawTile],
        to next: [DrawTile],
        progress: Double,
        kind: Kind,
        anchor: TreemapRect?
    ) -> [TreemapFrame] {
        let eased = easeOut(progress)
        let previousByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nextIDs = Set(next.map(\.id))
        var frames: [TreemapFrame] = []
        for tile in next {
            if let old = previousByID[tile.id] {
                var copy = tile
                copy.rect = interpolate(old.rect, tile.rect, eased)
                frames.append(TreemapFrame(
                    tile: copy,
                    opacity: 1,
                    usesPreparedLabel: true,
                    label: TreemapLabels.plan(
                        name: tile.name,
                        processCount: tile.processCount,
                        from: old.rect,
                        to: tile.rect,
                        fromValue: old.valueText,
                        toValue: tile.valueText,
                        progress: progress
                    )
                ))
            } else {
                var copy = tile
                let fromRect = kind == .drill ? anchor : nil
                if let fromRect {
                    copy.rect = interpolate(fromRect, tile.rect, eased)
                }
                frames.append(TreemapFrame(
                    tile: copy,
                    opacity: eased,
                    usesPreparedLabel: true,
                    label: TreemapLabels.plan(
                        name: tile.name,
                        processCount: tile.processCount,
                        from: fromRect ?? tile.rect,
                        to: tile.rect,
                        fromValue: nil,
                        toValue: tile.valueText,
                        progress: progress
                    )
                ))
            }
        }
        for tile in previous where !nextIDs.contains(tile.id) {
            var copy = tile
            let toRect: TreemapRect
            if kind == .back, let anchor {
                copy.rect = interpolate(tile.rect, anchor, eased)
                toRect = anchor
            } else {
                toRect = tile.rect
            }
            frames.append(TreemapFrame(
                tile: copy,
                opacity: 1 - eased,
                usesPreparedLabel: true,
                label: TreemapLabels.plan(
                    name: tile.name,
                    processCount: tile.processCount,
                    from: tile.rect,
                    to: toRect,
                    fromValue: tile.valueText,
                    toValue: tile.valueText,
                    progress: progress
                )
            ))
        }
        return frames
    }
}
