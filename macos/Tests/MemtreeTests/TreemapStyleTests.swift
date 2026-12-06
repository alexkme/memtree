import AppKit
import XCTest
@testable import MemtreeCore

final class TreemapStyleTests: XCTestCase {
    func testPaletteNormalizationAndContrast() {
        XCTAssertEqual(TreemapPalette.resolved("nope").id, "current")
        XCTAssertEqual(TreemapPalette.resolved("Pastel").id, "current")
        XCTAssertEqual(TreemapPalette.resolved("vivid").id, "vivid")
        XCTAssertEqual(TreemapColorMode.resolved("nope"), .category)
        XCTAssertEqual(TreemapColorMode.resolved("distinct"), .distinct)
        XCTAssertEqual(TreemapPalette.current.browser, TreemapRGB(r: 0.90, g: 0.45, b: 0.18))
        XCTAssertEqual(TreemapPalette.current.developer, TreemapRGB(r: 0.42, g: 0.36, b: 0.78))
        XCTAssertEqual(TreemapPalette.current.vm, TreemapRGB(r: 0.12, g: 0.55, b: 0.58))
        XCTAssertEqual(TreemapPalette.current.app, TreemapRGB(r: 0.22, g: 0.45, b: 0.78))
        XCTAssertEqual(TreemapPalette.current.system, TreemapRGB(r: 0.42, g: 0.45, b: 0.48))
        XCTAssertEqual(TreemapPalette.current.other, TreemapRGB(r: 0.55, g: 0.48, b: 0.40))
        XCTAssertFalse(TreemapInk.meets(TreemapInk.droppedGray, minimum: TreemapInk.minimumContrast))
        XCTAssertFalse(TreemapPalette.shipped.contains { $0.id == "gray" })
        for palette in TreemapPalette.shipped {
            XCTAssertGreaterThanOrEqual(palette.distinct.count, 8)
            XCTAssertLessThanOrEqual(palette.distinct.count, 12)
            let minimum = palette.id == "current" ? TreemapInk.minimumCurrentContrast : TreemapInk.minimumContrast
            for color in palette.swatches {
                XCTAssertTrue(TreemapInk.meets(color, minimum: minimum), "\(palette.id) \(color)")
            }
        }
        XCTAssertEqual(TreemapInk.forFill(TreemapPalette.pastel.browser), TreemapInk.dark)
        XCTAssertEqual(TreemapInk.forFill(TreemapPalette.current.browser), TreemapInk.dark)
        XCTAssertEqual(TreemapInk.forFill(TreemapPalette.current.developer), TreemapInk.white)
        XCTAssertEqual(TreemapInk.forFill(TreemapPalette.current.other), TreemapInk.dark)
    }

    func testDistinctHashIsStableAndOtherStaysOther() {
        XCTAssertEqual(TreemapDistinct.hash("a"), 0xE40C_292C)
        XCTAssertEqual(TreemapDistinct.hash("app:Safari.app"), 181_971_723)
        XCTAssertEqual(TreemapDistinct.index(id: "app:Safari.app", count: 10), 3)
        XCTAssertEqual(
            TreemapDistinct.index(id: "app:Safari.app", count: 10),
            TreemapDistinct.index(id: "app:Safari.app", count: 10)
        )
        let hashed = TreemapFill.resolve(
            palette: .current,
            mode: .distinct,
            category: .app,
            isOther: false,
            id: "app:Safari.app",
            watchColor: nil
        )
        XCTAssertEqual(hashed, TreemapPalette.current.distinct[3])
        let system = TreemapFill.resolve(
            palette: .current,
            mode: .distinct,
            category: .system,
            isOther: false,
            id: "system",
            watchColor: "none"
        )
        XCTAssertEqual(system, TreemapPalette.current.distinct[TreemapDistinct.index(id: "system", count: 10)])
        XCTAssertNotEqual(system, TreemapPalette.current.system)
        let other = TreemapFill.resolve(
            palette: .vivid,
            mode: .distinct,
            category: .other,
            isOther: true,
            id: "other",
            watchColor: nil
        )
        XCTAssertEqual(other, TreemapPalette.vivid.other)
        let category = TreemapFill.resolve(
            palette: .current,
            mode: .category,
            category: .browser,
            isOther: false,
            id: "browser",
            watchColor: "none"
        )
        XCTAssertEqual(category, TreemapPalette.current.browser)
    }

    func testWatchCapStoreAndFillPriority() {
        var list: [GroupWatch] = []
        for index in 0..<GroupWatchList.limit {
            XCTAssertEqual(GroupWatchList.upsert(&list, id: "app-\(index)", name: "App \(index)"), .added)
        }
        XCTAssertEqual(GroupWatchList.upsert(&list, id: "overflow", name: "Overflow"), .full)
        XCTAssertEqual(list.count, 8)
        XCTAssertFalse(list.contains { $0.id == "overflow" })
        XCTAssertEqual(GroupWatchList.upsert(&list, id: "app-3", name: "App 3", color: "blue", outline: "thick"), .updated)
        XCTAssertEqual(list.first { $0.id == "app-3" }?.color, "blue")
        XCTAssertEqual(GroupWatchList.upsert(&list, id: "other", name: "Other"), .rejected)
        XCTAssertEqual(GroupWatchList.upsert(&list, id: "", name: "Empty"), .rejected)
        XCTAssertTrue(GroupWatchList.remove(&list, id: "app-3"))
        XCTAssertEqual(GroupWatchList.upsert(&list, id: "overflow", name: "Overflow"), .added)

        let stored = GroupWatch(
            id: "ghost:missing",
            color: "nope",
            outline: "bogus",
            name: "Gone"
        )
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = SettingsStore(defaults: defaults)
        store.saveWatches([stored])
        let loaded = store.loadWatches()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].id, "ghost:missing")
        XCTAssertEqual(loaded[0].color, "nope")
        XCTAssertEqual(loaded[0].outline, "none")
        XCTAssertEqual(loaded[0].name, "Gone")

        let preset = TreemapFill.resolve(
            palette: .current,
            mode: .distinct,
            category: .app,
            isOther: false,
            id: "app:Safari.app",
            watchColor: "red"
        )
        XCTAssertEqual(preset, GroupWatchPreset.color(for: "red"))
        let plain = TreemapFill.resolve(
            palette: .current,
            mode: .category,
            category: .app,
            isOther: false,
            id: "app",
            watchColor: "nope"
        )
        XCTAssertEqual(plain, TreemapPalette.current.app)
        XCTAssertEqual(WatchOutline.resolved("stroke").lineWidth, 2)
        XCTAssertEqual(WatchOutline.resolved("thick").lineWidth, 4)
        XCTAssertEqual(WatchOutline.resolved("nope"), .none)
    }

    func testWatchDiscMatchesFillAndNoneIsEmpty() throws {
        XCTAssertNil(WatchColorDisc.fill(for: GroupWatchPreset.noneID))
        XCTAssertNil(WatchColorDisc.fill(for: ""))
        XCTAssertNil(WatchColorDisc.fill(for: "nope"))
        let none = try sample(WatchColorDisc.image(for: GroupWatchPreset.noneID))
        XCTAssertFalse(none.image.isTemplate)
        XCTAssertEqual(none.image.size, NSSize(width: WatchColorDisc.pointSize, height: WatchColorDisc.pointSize))
        XCTAssertLessThan(none.center.alphaComponent, 0.15)
        XCTAssertGreaterThan(none.peakAlpha, 0.4)

        for preset in GroupWatchPreset.all {
            let fill = try XCTUnwrap(WatchColorDisc.fill(for: preset.id))
            XCTAssertEqual(fill, preset.color)
            XCTAssertEqual(
                fill,
                TreemapFill.resolve(
                    palette: .current,
                    mode: .distinct,
                    category: .app,
                    isOther: false,
                    id: "app:watched",
                    watchColor: preset.id
                )
            )
            let sampled = try sample(WatchColorDisc.image(for: preset.id))
            XCTAssertFalse(sampled.image.isTemplate)
            XCTAssertEqual(sampled.image.size, NSSize(width: 12, height: 12))
            XCTAssertGreaterThan(sampled.center.alphaComponent, 0.9)
            XCTAssertEqual(sampled.center.redComponent, fill.r, accuracy: 0.05, preset.id)
            XCTAssertEqual(sampled.center.greenComponent, fill.g, accuracy: 0.05, preset.id)
            XCTAssertEqual(sampled.center.blueComponent, fill.b, accuracy: 0.05, preset.id)
        }
    }

    private func sample(_ image: NSImage) throws -> (image: NSImage, center: NSColor, peakAlpha: CGFloat) {
        let side = 12
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: side,
                pixelsHigh: side,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
        NSGraphicsContext.restoreGraphicsState()
        let center = try XCTUnwrap(rep.colorAt(x: side / 2, y: side / 2)?.usingColorSpace(.sRGB))
        var peak: CGFloat = 0
        for y in 0..<side {
            for x in 0..<side {
                peak = max(peak, rep.colorAt(x: x, y: y)?.alphaComponent ?? 0)
            }
        }
        return (image, center, peak)
    }

    func testWatchedGroupIsPromotedOutOfOther() {
        let ranked = (0..<25).map { index in
            TreemapItem(id: "g\(index)", name: "g\(index)", value: Double(25 - index), category: .app, childCount: 1, pid: nil)
        }
        let plain = TreemapPaging.page(items: ranked, offset: 0, pageSize: 20)
        XCTAssertEqual(plain.last?.isOther, true)
        XCTAssertEqual(plain.last?.value, 15)
        let promoted = TreemapPaging.page(items: ranked, offset: 0, pageSize: 20, watched: ["g24"])
        XCTAssertEqual(promoted.filter { $0.id == "g24" }.count, 1)
        XCTAssertEqual(promoted.last?.isOther, true)
        XCTAssertEqual(promoted.last?.value, 14)
        XCTAssertEqual(promoted.filter { !$0.isOther }.count, 21)
        let already = TreemapPaging.page(items: ranked, offset: 0, pageSize: 20, watched: ["g0"])
        XCTAssertEqual(already.filter { $0.id == "g0" }.count, 1)
        XCTAssertEqual(already.filter { !$0.isOther }.count, 20)
        let wide = (0..<60).map { index in
            TreemapItem(id: "g\(index)", name: "g\(index)", value: Double(60 - index), category: .app, childCount: 1, pid: nil)
        }
        let second = TreemapPaging.page(items: wide, offset: 20, pageSize: 20, watched: ["g5", "g50"])
        XCTAssertFalse(second.contains { $0.id == "g5" })
        XCTAssertTrue(second.contains { $0.id == "g50" && !$0.isOther })
        let rest = (0..<4).map { index in
            TreemapItem(id: "g\(index)", name: "g\(index)", value: Double(4 - index), category: .app, childCount: 1, pid: nil)
        }
        let clear = TreemapPaging.page(items: rest, offset: 0, pageSize: 2, watched: ["g2", "g3"])
        XCTAssertFalse(clear.contains { $0.isOther })
        XCTAssertEqual(clear.map(\.id), ["g0", "g1", "g2", "g3"])
    }
}
