import XCTest
@testable import MemtreeCore

final class TreemapWindowTitleTests: XCTestCase {
    func testTitleOmitsTheRefreshTime() {
        XCTAssertEqual(TreemapWindowTitle.text(total: "12 GB", unreadable: 0), "Total 12 GB")
        XCTAssertEqual(TreemapWindowTitle.text(total: "1.2%", unreadable: 3), "Total 1.2% · 3 unreadable")
        XCTAssertFalse(TreemapWindowTitle.text(total: "12 GB", unreadable: 0).contains(":"))
    }
}

final class TreemapCornerTests: XCTestCase {
    func testBottomRadiusIsConcentricWithTheWindow() {
        XCTAssertEqual(TreemapCorners.bottomRadius(windowRadius: 16, margin: 0), 16)
        XCTAssertEqual(TreemapCorners.bottomRadius(windowRadius: 16, margin: 5), 11)
        XCTAssertEqual(TreemapCorners.bottomRadius(windowRadius: 10, margin: 12), 0)
        XCTAssertEqual(TreemapCorners.bottomRadius(windowRadius: 16, margin: -3), 16)
    }

    func testWindowEdgesAreFlushAndSharedEdgesKeepTheGap() {
        let canvas = CGSize(width: 200, height: 100)
        let bottomLeft = TreemapTileEdges.insets(
            tile: TreemapRect(x: 0, y: 0, width: 80, height: 40),
            canvasWidth: canvas.width,
            canvasHeight: canvas.height
        )
        XCTAssertEqual(bottomLeft, TreemapTileEdges.Insets(left: 0, top: 1, right: 1, bottom: 0))

        let bottomRight = TreemapTileEdges.insets(
            tile: TreemapRect(x: 120, y: 0, width: 80, height: 40),
            canvasWidth: canvas.width,
            canvasHeight: canvas.height
        )
        XCTAssertEqual(bottomRight, TreemapTileEdges.Insets(left: 1, top: 1, right: 0, bottom: 0))

        let interior = TreemapTileEdges.insets(
            tile: TreemapRect(x: 40, y: 20, width: 50, height: 30),
            canvasWidth: canvas.width,
            canvasHeight: canvas.height
        )
        XCTAssertEqual(interior, TreemapTileEdges.Insets(left: 1, top: 1, right: 1, bottom: 1))

        let topEdge = TreemapTileEdges.insets(
            tile: TreemapRect(x: 0, y: 60, width: 200, height: 40),
            canvasWidth: canvas.width,
            canvasHeight: canvas.height
        )
        XCTAssertEqual(topEdge.top, 1)
        XCTAssertEqual(topEdge.left, 0)
        XCTAssertEqual(topEdge.right, 0)
        XCTAssertEqual(topEdge.bottom, 1)

        let paint = TreemapTileEdges.paintRect(
            tile: CGRect(x: 0, y: 0, width: 80, height: 40),
            canvas: canvas
        )
        XCTAssertEqual(paint, CGRect(x: 0, y: 0, width: 79, height: 39))
    }

    func testHighlightFollowsTheBottomCornerInsideHalfTheStroke() {
        let canvas = CGSize(width: 200, height: 100)
        let corner = TreemapHighlight.shape(
            tile: CGRect(x: 0, y: 0, width: 80, height: 50),
            canvas: canvas,
            cornerRadius: 16
        )
        XCTAssertEqual(corner?.rect, CGRect(x: 1.5, y: 1.5, width: 77, height: 47))
        XCTAssertEqual(corner?.bottomLeft, 14.5)
        XCTAssertEqual(corner?.bottomRight, 0)

        let interior = TreemapHighlight.shape(
            tile: CGRect(x: 20, y: 20, width: 40, height: 30),
            canvas: canvas,
            cornerRadius: 16
        )
        XCTAssertEqual(interior?.bottomLeft, 0)
        XCTAssertEqual(interior?.bottomRight, 0)

        let path = TreemapRenderer.cornerPath(
            corner!.rect,
            bottomLeft: corner!.bottomLeft,
            bottomRight: corner!.bottomRight
        )
        XCTAssertFalse(path.contains(CGPoint(x: 1.6, y: 1.6)))
        XCTAssertTrue(path.contains(CGPoint(x: 30, y: 20)))
    }

    func testMeasuredWindowCornerMatchesMacOS26AndFallsBackAboveZero() {
        XCTAssertGreaterThan(CornerCurve.fallbackRadius, 0)
        XCTAssertEqual(CornerCurve.fallbackRadius, 16)
        // 50% alpha contour of a titled window on macOS 26.5, in nominal points.
        let sample = [15, 10, 8, 6, 5, 4, 3, 3, 2, 2, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(CornerCurve.radius(crossings: sample) ?? -1, 16, accuracy: 0.5)
        XCTAssertEqual(CornerCurve.alphaByteIndex(bitmapInfo: 8194, bytesPerPixel: 4), 3)
        XCTAssertNil(CornerCurve.radius(crossings: Array(repeating: 0, count: 16)))
    }
}

final class TreemapMotionTests: XCTestCase {
    func testEaseOutCubic() {
        XCTAssertEqual(TreemapMotion.easeOut(0), 0)
        XCTAssertEqual(TreemapMotion.easeOut(1), 1)
        XCTAssertEqual(TreemapMotion.easeOut(0.5), 0.875, accuracy: 0.000_001)
        XCTAssertEqual(TreemapMotion.easeOut(-1), 0)
        XCTAssertEqual(TreemapMotion.easeOut(2), 1)
        XCTAssertEqual(TreemapMotion.duration, 0.25, accuracy: 0.000_001)
    }

    func testAnimationPlaysOnlyForDrillBackAndRefresh() {
        XCTAssertTrue(TreemapMotion.plays(enabled: true, reduceMotion: false, kind: .drill))
        XCTAssertTrue(TreemapMotion.plays(enabled: true, reduceMotion: false, kind: .back))
        XCTAssertTrue(TreemapMotion.plays(enabled: true, reduceMotion: false, kind: .refresh))
        XCTAssertFalse(TreemapMotion.plays(enabled: true, reduceMotion: false, kind: nil))
        XCTAssertFalse(TreemapMotion.plays(enabled: false, reduceMotion: false, kind: .drill))
        XCTAssertFalse(TreemapMotion.plays(enabled: true, reduceMotion: true, kind: .refresh))
    }

    func testLabelsStayVisibleAndOnlyFadeWhenTheyAppearOrDisappear() {
        XCTAssertTrue(TreemapMotion.isFinished(1))
        XCTAssertFalse(TreemapMotion.isFinished(0.25))
        let large = rect(0, 0, 200, 80)
        let stillLarge = rect(4, 4, 160, 60)
        let tiny = rect(0, 0, 12, 10)
        let steady = TreemapLabels.plan(
            name: "Chrome",
            processCount: 1,
            from: large,
            to: stillLarge,
            fromValue: "1 GB",
            toValue: "2 GB",
            progress: 0.5
        )
        XCTAssertEqual(steady?.opacity ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(steady?.valueText, "1 GB")
        XCTAssertEqual(steady?.nameSize, 12 as CGFloat)
        XCTAssertEqual(steady?.title, "Chrome")

        let finished = TreemapLabels.plan(
            name: "Chrome",
            processCount: 1,
            from: large,
            to: stillLarge,
            fromValue: "1 GB",
            toValue: "2 GB",
            progress: 1
        )
        XCTAssertEqual(finished?.valueText, "2 GB")
        XCTAssertEqual(finished?.title, steady?.title)
        XCTAssertEqual(finished?.nameSize, steady?.nameSize)

        let fading = TreemapLabels.plan(
            name: "Chrome",
            processCount: 1,
            from: large,
            to: tiny,
            fromValue: "1 GB",
            toValue: "2 GB",
            progress: 0.5
        )
        XCTAssertEqual(fading?.opacity ?? -1, 1 - TreemapMotion.easeOut(0.5), accuracy: 0.000_001)
        XCTAssertEqual(fading?.valueText, "1 GB")

        let appearing = TreemapLabels.plan(
            name: "Chrome",
            processCount: 1,
            from: tiny,
            to: large,
            fromValue: "1 GB",
            toValue: "2 GB",
            progress: 0.5
        )
        XCTAssertEqual(appearing?.opacity ?? -1, TreemapMotion.easeOut(0.5), accuracy: 0.000_001)
        XCTAssertNil(TreemapLabels.plan(
            name: "Chrome",
            processCount: 1,
            from: tiny,
            to: tiny,
            fromValue: "1 GB",
            toValue: "1 GB",
            progress: 0.5
        ))
    }

    func testEllipsisIsFixedFromTheTighterRect() {
        let wide = rect(0, 0, 280, 80)
        let narrow = rect(0, 0, 48, 36)
        let start = TreemapLabels.plan(
            name: "LogiPluginService",
            processCount: 3,
            from: wide,
            to: narrow,
            fromValue: "10 MB",
            toValue: "12 MB",
            progress: 0
        )
        let middle = TreemapLabels.plan(
            name: "LogiPluginService",
            processCount: 3,
            from: wide,
            to: narrow,
            fromValue: "10 MB",
            toValue: "12 MB",
            progress: 0.5
        )
        let contentWidth = CGFloat(narrow.width) - TreemapLabels.padX * 2
        let expected = TreemapRenderer.tileTitle(
            DrawTile(
                id: "x",
                name: "LogiPluginService",
                valueText: "",
                category: .app,
                isOther: false,
                rect: narrow,
                processCount: 3
            ),
            size: 11,
            width: contentWidth
        )
        XCTAssertEqual(start?.title, expected)
        XCTAssertEqual(middle?.title, expected)
        XCTAssertEqual(start?.nameSize, 11 as CGFloat)
        XCTAssertNotEqual(expected, "LogiPluginService · 3")
    }

    func testMatchedTilesInterpolateAndUnmatchedTilesOnlyFadeOnRefresh() {
        let before = [
            tile("chrome", rect(0, 0, 10, 10)),
            tile("old", rect(30, 0, 8, 8))
        ]
        let after = [
            tile("chrome", rect(0, 20, 40, 10)),
            tile("new", rect(5, 5, 12, 12))
        ]
        let mid = TreemapMotion.frames(from: before, to: after, progress: 0.5, kind: .refresh, anchor: rect(1, 1, 2, 2))
        let chrome = frame("chrome", in: mid)
        XCTAssertEqual(chrome.tile.rect.x, 0, accuracy: 0.000_001)
        XCTAssertEqual(chrome.tile.rect.y, 17.5, accuracy: 0.000_001)
        XCTAssertEqual(chrome.tile.rect.width, 36.25, accuracy: 0.000_001)
        XCTAssertEqual(chrome.tile.rect.height, 10, accuracy: 0.000_001)
        XCTAssertEqual(chrome.opacity, 1, accuracy: 0.000_001)

        let born = frame("new", in: mid)
        XCTAssertEqual(born.tile.rect, rect(5, 5, 12, 12))
        XCTAssertEqual(born.opacity, 0.875, accuracy: 0.000_001)

        let gone = frame("old", in: mid)
        XCTAssertEqual(gone.tile.rect, rect(30, 0, 8, 8))
        XCTAssertEqual(gone.opacity, 0.125, accuracy: 0.000_001)
    }

    func testDrillGrowsNewTilesFromThePressedRectangle() {
        let anchor = rect(4, 6, 20, 10)
        let before = [tile("other", rect(4, 6, 20, 10), other: true)]
        let after = [tile("node", rect(0, 0, 80, 40))]
        let start = TreemapMotion.frames(from: before, to: after, progress: 0, kind: .drill, anchor: anchor)
        let grown = frame("node", in: start)
        XCTAssertEqual(grown.tile.rect, anchor)
        XCTAssertEqual(grown.opacity, 0, accuracy: 0.000_001)
        let end = TreemapMotion.frames(from: before, to: after, progress: 1, kind: .drill, anchor: anchor)
        XCTAssertEqual(frame("node", in: end).tile.rect, rect(0, 0, 80, 40))
        XCTAssertEqual(frame("node", in: end).opacity, 1, accuracy: 0.000_001)
        let leaving = frame("other", in: start)
        XCTAssertEqual(leaving.tile.rect, rect(4, 6, 20, 10))
        XCTAssertEqual(leaving.opacity, 1, accuracy: 0.000_001)
    }

    func testBackShrinksLeavingTilesIntoTheAnchor() {
        let anchor = rect(4, 6, 20, 10)
        let before = [tile("node", rect(0, 0, 80, 40))]
        let after = [tile("other", anchor, other: true)]
        let start = TreemapMotion.frames(from: before, to: after, progress: 0, kind: .back, anchor: anchor)
        XCTAssertEqual(frame("node", in: start).tile.rect, rect(0, 0, 80, 40))
        XCTAssertEqual(frame("node", in: start).opacity, 1, accuracy: 0.000_001)
        let end = TreemapMotion.frames(from: before, to: after, progress: 1, kind: .back, anchor: anchor)
        XCTAssertEqual(frame("node", in: end).tile.rect, anchor)
        XCTAssertEqual(frame("node", in: end).opacity, 0, accuracy: 0.000_001)
        XCTAssertEqual(frame("other", in: start).opacity, 0, accuracy: 0.000_001)
        XCTAssertEqual(frame("other", in: end).tile.rect, anchor)
    }

    func testIdenticalLayoutsDoNotNeedMotion() {
        let tiles = [tile("a", rect(0, 0, 1, 1))]
        XCTAssertFalse(TreemapMotion.needsMotion(from: tiles, to: tiles))
        XCTAssertTrue(TreemapMotion.needsMotion(from: tiles, to: [tile("a", rect(1, 0, 1, 1))]))
        XCTAssertTrue(TreemapMotion.needsMotion(from: tiles, to: []))
    }

    func testSubpointMovementSkipsTheAnimation() {
        let before = [tile("a", rect(0, 0, 40, 20)), tile("b", rect(40, 0, 20, 20))]
        let barely = [tile("a", rect(0.4, 0, 39.2, 20)), tile("b", rect(40, 0.9, 20, 19.2))]
        XCTAssertFalse(TreemapMotion.needsMotion(from: before, to: barely))
        let onePoint = [tile("a", rect(0, 0, 40, 20)), tile("b", rect(41, 0, 20, 20))]
        XCTAssertTrue(TreemapMotion.needsMotion(from: before, to: onePoint))
        XCTAssertTrue(TreemapMotion.needsMotion(from: before, to: [tile("a", rect(0, 0, 40, 20))]))
    }

    func testAnimationSettingDefaultsOnAndIsRemembered() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.load().animateTreemap)
        var settings = AppSettings.default
        settings.animateTreemap = false
        store.save(settings)
        XCTAssertFalse(store.load().animateTreemap)
        XCTAssertTrue(AppSettings.default.animateTreemap)
    }

    private func tile(_ id: String, _ rect: TreemapRect, other: Bool = false) -> DrawTile {
        DrawTile(
            id: id,
            name: id,
            valueText: "1",
            category: other ? .other : .app,
            isOther: other,
            rect: rect
        )
    }

    private func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> TreemapRect {
        TreemapRect(x: x, y: y, width: width, height: height)
    }

    private func frame(_ id: String, in frames: [TreemapFrame]) -> TreemapFrame {
        guard let frame = frames.first(where: { $0.tile.id == id }) else {
            XCTFail("missing \(id)")
            return TreemapFrame(tile: tile(id, rect(0, 0, 0, 0)), opacity: -1)
        }
        return frame
    }
}
