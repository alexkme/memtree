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

    func testLabelsStayHiddenUntilTheTransitionEnds() {
        XCTAssertFalse(TreemapMotion.showsLabels(progress: 0))
        XCTAssertFalse(TreemapMotion.showsLabels(progress: 0.999))
        XCTAssertTrue(TreemapMotion.showsLabels(progress: 1))
        XCTAssertTrue(TreemapMotion.isFinished(1))
        XCTAssertFalse(TreemapMotion.isFinished(0.25))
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
