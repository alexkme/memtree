import XCTest
@testable import MemtreeCore

final class GroupSeriesStoreTests: XCTestCase {
    func testRecordSelectsTheOperatingPointAndSkipsTheNextMinute() throws {
        let directory = try temporaryDirectory()
        let store = GroupSeriesStore(directory: directory)
        let now: Int64 = 1_700_000_000_000
        XCTAssertTrue(store.isDue(nowMs: now))
        store.record([
            GroupObservation(id: "app:tiny", name: "Tiny", memoryBytes: UInt64(16) << 20, cpuPercent: nil),
            GroupObservation(id: "app:big", name: "Big", memoryBytes: UInt64(40) << 20, cpuPercent: 1.5),
            GroupObservation(id: "app:hot", name: "Hot", memoryBytes: UInt64(1) << 20, cpuPercent: 9)
        ], nowMs: now)
        store.record([
            GroupObservation(id: "app:big", name: "Big", memoryBytes: UInt64(99) << 20, cpuPercent: 1)
        ], nowMs: now + 60_000)
        let saved = GroupSeriesFile.load(directory: directory)
        let series = try XCTUnwrap(saved.series)
        XCTAssertFalse(saved.missing)
        XCTAssertFalse(saved.corrupt)
        XCTAssertTrue(series.oneMinute.isEmpty)
        XCTAssertEqual(series.fiveMinute.count, 1)
        XCTAssertEqual(series.ids, ["app:big", "app:hot"])
        XCTAssertEqual(series.fiveMinute[0].entries[0].memoryBytes, UInt64(40) << 20)
        XCTAssertEqual(series.fiveMinute[0].entries[0].cpuCenti, 150)
        XCTAssertFalse(series.fiveMinute[0].entries.contains { series.ids[$0.idIndex].contains("/") })
        let again = try XCTUnwrap(GroupSeriesCodec.decode(Data(contentsOf: directory.appendingPathComponent("groups.bin"))))
        XCTAssertEqual(again, series)
    }

    func testMissingAndCorruptFilesAreEmptyAndARecordReplacesCorruption() throws {
        let missingDirectory = try temporaryDirectory()
        XCTAssertTrue(GroupSeriesFile.load(directory: missingDirectory).missing)
        let store = GroupSeriesStore(directory: missingDirectory)
        XCTAssertTrue(store.loadState().missing)

        let corruptDirectory = try temporaryDirectory()
        try Data("not a series".utf8).write(to: corruptDirectory.appendingPathComponent("groups.bin"))
        let corrupt = GroupSeriesStore(directory: corruptDirectory)
        XCTAssertTrue(corrupt.loadState().corrupt)
        XCTAssertFalse(corrupt.loadState().missing)
        corrupt.record([
            GroupObservation(id: "app:big", name: "Big", memoryBytes: UInt64(40) << 20, cpuPercent: nil)
        ], nowMs: 1_700_000_000_000)
        let healed = GroupSeriesFile.load(directory: corruptDirectory)
        XCTAssertFalse(healed.corrupt)
        XCTAssertEqual(healed.series?.fiveMinute.count, 1)
        XCTAssertEqual(healed.series?.ids, ["app:big"])
    }

    func testOperatingRetentionCapsFiveMinuteSamplesAndDropsOneMinuteRows() {
        var series = GroupSeries()
        let now: Int64 = 1_700_000_000_000
        series.oneMinute = [GroupSample(timestampMs: now, entries: [])]
        for index in 0..<2017 {
            let stamp = now - Int64(2016 - index) * GroupSeriesCodec.fiveMs
            GroupSeriesCodec.appendOperatingSample([
                GroupObservation(id: "app:a", name: "A", memoryBytes: UInt64(32 + index) << 20, cpuPercent: nil)
            ], at: stamp, into: &series)
        }
        XCTAssertTrue(series.oneMinute.isEmpty)
        XCTAssertEqual(series.fiveMinute.count, 2016)
        XCTAssertEqual(series.fiveMinute.first?.entries.first?.memoryBytes, UInt64(33) << 20)
        XCTAssertEqual(series.fiveMinute.last?.timestampMs, now)
        var ancient = GroupSeries(fiveMinute: [
            GroupSample(timestampMs: now - 8 * GroupSeriesCodec.dayMs, entries: [])
        ])
        GroupSeriesCodec.trim(&ancient, nowMs: now, retention: .operating)
        XCTAssertTrue(ancient.fiveMinute.isEmpty)
    }

    func testTrendFollowsTheSameRingAsCoverage() {
        let now: Int64 = 1_700_000_300_000
        var series = GroupSeries(ids: ["app:cursor", "app:other"], names: ["Cursor", "Other"])
        for index in 0..<4 {
            series.fiveMinute.append(GroupSample(
                timestampMs: now - Int64(3 - index) * GroupSeriesCodec.fiveMs,
                entries: [GroupEntry(idIndex: 0, memoryBytes: UInt64(1000 + index), cpuCenti: 150, cpuValid: true)]
            ))
        }
        let query = GroupCoverageQuery(
            oneMinuteEnabled: false,
            sinceMs: series.fiveMinute[0].timestampMs,
            nowMs: series.fiveMinute[3].timestampMs
        )
        let trend = GroupSeriesCodec.trend(series: series, id: "app:cursor", query: query)
        XCTAssertTrue(trend.available)
        XCTAssertEqual(trend.points.map(\.memoryBytes), [1000, 1001, 1002, 1003])
        let unknown = GroupSeriesCodec.trend(series: series, id: "pid:42", query: query)
        XCTAssertFalse(unknown.available)
        var minute = series
        minute.fiveMinute = []
        minute.oneMinute = [GroupSample(timestampMs: now, entries: [
            GroupEntry(idIndex: 0, memoryBytes: 50, cpuCenti: 100, cpuValid: true)
        ])]
        let minuteQuery = GroupCoverageQuery(sinceMs: now, nowMs: now)
        let minuteTrend = GroupSeriesCodec.trend(series: minute, id: "app:cursor", query: minuteQuery)
        XCTAssertTrue(minuteTrend.available)
        XCTAssertEqual(minuteTrend.points.first?.cpuCenti, 100)
        let averaged = GroupSeriesCodec.rollupFive([
            GroupSample(timestampMs: 60_000, entries: [GroupEntry(idIndex: 0, memoryBytes: 10, cpuCenti: 100, cpuValid: true)]),
            GroupSample(timestampMs: 120_000, entries: [GroupEntry(idIndex: 0, memoryBytes: 30, cpuCenti: 300, cpuValid: true)])
        ])
        XCTAssertEqual(averaged.entries.first?.memoryBytes, 20)
        XCTAssertEqual(averaged.entries.first?.cpuCenti, 200)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }
}
