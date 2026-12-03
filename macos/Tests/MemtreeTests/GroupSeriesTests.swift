import XCTest
@testable import MemtreeCore

enum GroupSeriesFiles {
    static func golden() -> GroupSeries {
        GroupSeries(
            ids: ["app:Notes.app", "proc:WindowServer"],
            names: ["Notes", "WindowServer"],
            oneMinute: [
                GroupSample(timestampMs: 1_700_000_000_000, entries: [
                    GroupEntry(idIndex: 0, memoryBytes: 33_554_432, cpuCenti: 150, cpuValid: true),
                    GroupEntry(idIndex: 1, memoryBytes: 20_971_520, cpuCenti: 0, cpuValid: false),
                ]),
            ],
            fiveMinute: [
                GroupSample(timestampMs: 1_700_000_300_000, entries: [
                    GroupEntry(idIndex: 0, memoryBytes: 34_603_008, cpuCenti: 175, cpuValid: true),
                ]),
            ]
        )
    }

    static func sized(oneCount: Int, fiveCount: Int, entriesPerSample: Int) -> GroupSeries {
        precondition(entriesPerSample <= 64)
        var ids: [String] = []
        var names: [String] = []
        for index in 0..<64 {
            ids.append(String(format: "app:Group%04d.app", index))
            names.append(String(format: "Group %04d", index))
        }
        let now: Int64 = 1_700_000_000_000
        func fill(count: Int, step: Int64) -> [GroupSample] {
            (0..<count).map { sampleIndex in
                let entries = (0..<entriesPerSample).map { entryIndex in
                    GroupEntry(
                        idIndex: (sampleIndex + entryIndex) % 64,
                        memoryBytes: UInt64(32 + entryIndex) << 20,
                        cpuCenti: entryIndex % 5 == 0 ? 0 : 100 + entryIndex * 10,
                        cpuValid: entryIndex % 5 != 0
                    )
                }
                return GroupSample(
                    timestampMs: now - Int64(count - 1 - sampleIndex) * step,
                    entries: entries
                )
            }
        }
        return GroupSeries(
            ids: ids,
            names: names,
            oneMinute: fill(count: oneCount, step: GroupSeriesCodec.minuteMs),
            fiveMinute: fill(count: fiveCount, step: GroupSeriesCodec.fiveMs)
        )
    }

    static func goldenHex() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("windows/tests/fixtures/groups-mgp1.hex")
        let text = try String(contentsOf: url, encoding: .utf8)
        var bytes: [UInt8] = []
        var high: UInt8?
        for scalar in text.unicodeScalars {
            let nibble: UInt8?
            if scalar >= "0" && scalar <= "9" {
                nibble = UInt8(scalar.value - 48)
            } else if scalar >= "a" && scalar <= "f" {
                nibble = UInt8(scalar.value - 87)
            } else if scalar >= "A" && scalar <= "F" {
                nibble = UInt8(scalar.value - 55)
            } else {
                nibble = nil
            }
            guard let nibble else { continue }
            if let current = high {
                bytes.append(current << 4 | nibble)
                high = nil
            } else {
                high = nibble
            }
        }
        return Data(bytes)
    }
}

final class GroupSeriesTests: XCTestCase {
    private let mb: UInt64 = 1 << 20

    func testGoldenHexMatchesEncoder() throws {
        let bytes = try GroupSeriesFiles.goldenHex()
        XCTAssertEqual(bytes.count, 130)
        let encoded = try XCTUnwrap(GroupSeriesCodec.encode(GroupSeriesFiles.golden()))
        XCTAssertEqual(encoded, bytes)
        let decoded = try XCTUnwrap(GroupSeriesCodec.decode(bytes))
        XCTAssertEqual(decoded.ids, ["app:Notes.app", "proc:WindowServer"])
        XCTAssertEqual(decoded.names[1], "WindowServer")
        XCTAssertEqual(decoded.oneMinute[0].entries[0].cpuCenti, 150)
        XCTAssertFalse(decoded.oneMinute[0].entries[1].cpuValid)
        XCTAssertEqual(decoded.oneMinute[0].entries[1].memoryBytes, 20_971_520)
        XCTAssertEqual(decoded.fiveMinute[0].entries[0].memoryBytes, 34_603_008)
        XCTAssertEqual(GroupSeriesCodec.encode(decoded), bytes)
    }

    func testUnknownHeaderFlagsAreIgnoredAndCorruptFilesAreEmpty() throws {
        var flags = [UInt8](try GroupSeriesFiles.goldenHex())
        flags[6] = 0xff
        flags[7] = 0xff
        XCTAssertEqual(try XCTUnwrap(GroupSeriesCodec.decode(Data(flags))).oneMinute.count, 1)
        XCTAssertNil(GroupSeriesCodec.decode(Data()))
        var badMagic = flags
        badMagic[0] = 0x58
        XCTAssertNil(GroupSeriesCodec.decode(Data(badMagic)))
        var badVersion = [UInt8](try GroupSeriesFiles.goldenHex())
        badVersion[4] = 2
        XCTAssertNil(GroupSeriesCodec.decode(Data(badVersion)))
        var truncated = [UInt8](try GroupSeriesFiles.goldenHex())
        truncated.removeLast()
        XCTAssertNil(GroupSeriesCodec.decode(Data(truncated)))
        var extra = [UInt8](try GroupSeriesFiles.goldenHex())
        extra.append(0)
        XCTAssertNil(GroupSeriesCodec.decode(Data(extra)))

        var empty = [UInt8](repeating: 0, count: 16)
        empty[0] = 0x4d
        empty[1] = 0x47
        empty[2] = 0x50
        empty[3] = 0x31
        empty[4] = 1
        let series = try XCTUnwrap(GroupSeriesCodec.decode(Data(empty)))
        XCTAssertTrue(series.ids.isEmpty)
        XCTAssertTrue(series.oneMinute.isEmpty)

        var zeroStamp = [UInt8](try GroupSeriesFiles.goldenHex())
        for index in 71..<79 { zeroStamp[index] = 0 }
        XCTAssertNil(GroupSeriesCodec.decode(Data(zeroStamp)))
    }

    func testSelectionFloorsUnionAndCap() {
        var config = GroupSelectConfig(k: 1, kMax: 2, cpuUnion: 1, memoryFloor: 16 * mb, cpuFloor: 3)
        XCTAssertEqual(
            ids(GroupSeriesCodec.select([
                obs("A", 100 * mb, 1),
                obs("B", 80 * mb, 50),
                obs("C", 10 * mb, 40),
                obs("D", 1 * mb, 1),
            ], config: config)),
            ["A", "B"]
        )
        config.kMax = 3
        config.cpuUnion = 2
        XCTAssertEqual(
            ids(GroupSeriesCodec.select([
                obs("A", 100 * mb, 1),
                obs("B", 80 * mb, 50),
                obs("C", 10 * mb, 40),
            ], config: config)),
            ["A", "B", "C"]
        )
        config.k = 2
        config.kMax = 2
        XCTAssertEqual(
            ids(GroupSeriesCodec.select([
                obs("A", 100 * mb, 1),
                obs("B", 80 * mb, 50),
                obs("C", 10 * mb, 40),
            ], config: config)),
            ["A", "B"]
        )
        XCTAssertEqual(
            ids(GroupSeriesCodec.select([
                obs("floor", 16 * mb, 0),
                obs("under", 16 * mb - 1, 2.9),
                obs("cpu", 100, 3),
                obs("unknown", 100 * mb, nil),
                obs("low", 1 * mb, 2.999),
            ], config: .initial)),
            ["unknown", "floor", "cpu"]
        )
        config = GroupSelectConfig(k: 2, kMax: 2, cpuUnion: 0, memoryFloor: 16 * mb, cpuFloor: 3)
        XCTAssertEqual(
            ids(GroupSeriesCodec.select([
                obs("m", 50 * mb, 1),
                obs("a", 50 * mb, 9),
                obs("z", 10 * mb, nil),
            ], config: config)),
            ["a", "m"]
        )
    }

    func testOperatingPointKeepsTwentyLargeGroups() {
        var groups = (0..<25).map { index in
            obs(String(format: "m%02d", index), UInt64(40 + index) * mb, 1)
        }
        groups.append(obs("hot", mb, 80))
        groups.append(obs("floor16", 16 * mb, 0))
        let picked = GroupSeriesCodec.select(groups, config: .operating)
        XCTAssertEqual(picked.count, 20)
        XCTAssertFalse(picked.contains { $0.id == "hot" })
        XCTAssertFalse(picked.contains { $0.id == "floor16" })
        XCTAssertEqual(GroupRetention.operating.oneCapacity, 0)
        XCTAssertEqual(GroupRetention.operating.fiveCapacity, 2016)
    }

    func testPackedAppendMatchesTheObjectCodec() throws {
        let now = Int64(1_700_000_000_000)
        var series = GroupSeries()
        GroupSeriesCodec.appendOperatingSample([
            GroupObservation(id: "app:old", name: "Old", memoryBytes: 64 * mb, cpuPercent: nil)
        ], at: now - 8 * GroupSeriesCodec.dayMs, into: &series)
        GroupSeriesCodec.appendOperatingSample([
            GroupObservation(id: "app:big", name: "Big", memoryBytes: 40 * mb, cpuPercent: 1.5),
            GroupObservation(id: "app:mid", name: "Mid", memoryBytes: 32 * mb, cpuPercent: nil)
        ], at: now - GroupSeriesCodec.fiveMs, into: &series)
        let base = try XCTUnwrap(GroupSeriesCodec.encode(series))
        XCTAssertEqual(GroupSeriesCodec.inspect(base)?.lastFiveMs, now - GroupSeriesCodec.fiveMs)
        let observations = [
            GroupObservation(id: "app:big", name: "Bigger", memoryBytes: 80 * mb, cpuPercent: 9),
            GroupObservation(id: "app:hot", name: "Hot", memoryBytes: mb, cpuPercent: 12),
            GroupObservation(id: "app:tiny", name: "Tiny", memoryBytes: mb, cpuPercent: 0.5)
        ]
        let packed = try XCTUnwrap(GroupSeriesCodec.operatingPacked(appending: observations, at: now, to: base))
        var object = try XCTUnwrap(GroupSeriesCodec.decode(base))
        GroupSeriesCodec.appendOperatingSample(observations, at: now, into: &object)
        XCTAssertEqual(packed, GroupSeriesCodec.encode(object))
        let replaced = try XCTUnwrap(GroupSeriesCodec.operatingPacked(
            appending: observations, at: now, to: Data([0, 1, 2, 3])
        ))
        var fresh = GroupSeries()
        GroupSeriesCodec.appendOperatingSample(observations, at: now, into: &fresh)
        XCTAssertEqual(replaced, GroupSeriesCodec.encode(fresh))
    }

    func testPackedAppendCapsTheRingLikeTheObjectCodec() throws {
        let now = Int64(1_700_000_000_000)
        var series = GroupSeries()
        for index in 0..<2016 {
            let stamp = now - Int64(2015 - index) * GroupSeriesCodec.fiveMs
            GroupSeriesCodec.appendOperatingSample([
                GroupObservation(id: "app:a", name: "A", memoryBytes: 40 * mb, cpuPercent: nil)
            ], at: stamp, into: &series)
        }
        let base = try XCTUnwrap(GroupSeriesCodec.encode(series))
        let next = GroupObservation(id: "app:a", name: "A", memoryBytes: 48 * mb, cpuPercent: nil)
        let at = now + GroupSeriesCodec.fiveMs
        let packed = try XCTUnwrap(GroupSeriesCodec.operatingPacked(appending: [next], at: at, to: base))
        var object = try XCTUnwrap(GroupSeriesCodec.decode(base))
        GroupSeriesCodec.appendOperatingSample([next], at: at, into: &object)
        XCTAssertEqual(packed, GroupSeriesCodec.encode(object))
        let decoded = try XCTUnwrap(GroupSeriesCodec.decode(packed))
        XCTAssertEqual(decoded.fiveMinute.count, 2016)
        XCTAssertEqual(decoded.fiveMinute.first?.timestampMs, now - Int64(2014) * GroupSeriesCodec.fiveMs)
        XCTAssertEqual(decoded.fiveMinute.last?.entries.first?.memoryBytes, 48 * mb)
    }

    func testRollupAveragesIdsSeenAtLeastTwice() {
        let rolled = GroupSeriesCodec.rollupFive([
            minute(1_000, [entry(0, 10, 100, true), entry(1, 7, 0, false)]),
            minute(2_000, [entry(0, 20, 0, false), entry(1, 8, 0, false)]),
            minute(3_000, [entry(0, 30, 300, true)]),
            minute(4_000, [entry(0, 40, 200, true), entry(2, 9, 50, true)]),
            minute(5_000, [entry(0, 50, 0, false)]),
        ])
        XCTAssertEqual(rolled.timestampMs, 5_000)
        XCTAssertEqual(rolled.entries.map(\.idIndex), [0, 1])
        XCTAssertEqual(rolled.entries[0].memoryBytes, 30)
        XCTAssertEqual(rolled.entries[0].cpuCenti, 200)
        XCTAssertEqual(rolled.entries[1].memoryBytes, 7)
        XCTAssertFalse(rolled.entries[1].cpuValid)
        let half = GroupSeriesCodec.rollupFive([
            minute(1_000, [entry(0, 100, 100, true)]),
            minute(2_000, [entry(0, 101, 101, true)]),
        ])
        XCTAssertEqual(half.entries[0].memoryBytes, 100)
        XCTAssertEqual(half.entries[0].cpuCenti, 101)
    }

    func testFoldMatchesHostGaps() {
        var fold = GroupSeriesFold()
        XCTAssertNil(fold.push(minute(10_000, [entry(0, 1, 0, false)])))
        XCTAssertNil(fold.push(minute(40_000, [entry(0, 1, 0, false)])))
        XCTAssertEqual(fold.pending.count, 1)
        XCTAssertNil(fold.push(minute(100_000, [])))
        XCTAssertEqual(fold.pending.count, 2)
        fold.reset()
        XCTAssertNil(fold.push(minute(1_000, [])))
        XCTAssertNil(fold.push(minute(92_000, [])))
        XCTAssertEqual(fold.pending.count, 1)
        fold.reset()
        var emitted: GroupSample?
        for index in 0..<5 {
            emitted = fold.push(minute(1_000_000 + Int64(index) * 60_000, [entry(0, 5, 10, true)]))
        }
        XCTAssertEqual(emitted?.entries.count, 1)
        XCTAssertTrue(fold.pending.isEmpty)
    }

    func testTrimDropsStaleAndOverCapacitySamples() {
        let now: Int64 = 1_000_000_000_000
        var rings = GroupSeries(
            ids: ["a"],
            names: ["A"],
            oneMinute: [
                minute(now - GroupSeriesCodec.dayMs - GroupSeriesCodec.minuteMs, [entry(0, 1, 0, false)]),
                minute(now - 23 * 60 * GroupSeriesCodec.minuteMs, [entry(0, 2, 0, false)]),
                minute(now + 6 * GroupSeriesCodec.minuteMs, [entry(0, 3, 0, false)]),
            ],
            fiveMinute: [
                minute(now - 8 * GroupSeriesCodec.dayMs, [entry(0, 4, 0, false)]),
                minute(now - 6 * GroupSeriesCodec.dayMs, [entry(0, 5, 0, false)]),
            ]
        )
        GroupSeriesCodec.trim(&rings, nowMs: now, retention: .initial)
        XCTAssertEqual(rings.oneMinute.map { $0.entries[0].memoryBytes }, [2])
        XCTAssertEqual(rings.fiveMinute.map { $0.entries[0].memoryBytes }, [5])

        var capped = GroupSeries(oneMinute: [
            minute(now - 3 * GroupSeriesCodec.minuteMs, []),
            minute(now - 2 * GroupSeriesCodec.minuteMs, []),
            minute(now - GroupSeriesCodec.minuteMs, []),
        ])
        GroupSeriesCodec.trim(
            &capped,
            nowMs: now,
            retention: GroupRetention(oneCapacity: 2, fiveCapacity: 0, oneWindowMs: GroupSeriesCodec.dayMs, fiveWindowMs: 0)
        )
        XCTAssertEqual(capped.oneMinute.map(\.timestampMs), [
            now - 2 * GroupSeriesCodec.minuteMs,
            now - GroupSeriesCodec.minuteMs,
        ])
    }

    func testCoverageNonePartialAndFull() {
        let now: Int64 = 1_000_000_000_000
        let missing = GroupSeriesCodec.coverage(
            series: nil,
            query: GroupCoverageQuery(missing: true, sinceMs: now - GroupSeriesCodec.minuteMs, nowMs: now)
        )
        XCTAssertEqual(missing.status, "none")
        XCTAssertEqual(missing.reason, "missing")
        let corrupt = GroupSeriesCodec.coverage(
            series: nil,
            query: GroupCoverageQuery(corrupt: true, sinceMs: now - GroupSeriesCodec.minuteMs, nowMs: now)
        )
        XCTAssertEqual(corrupt.status, "none")
        XCTAssertEqual(corrupt.reason, "corrupt")

        var covered = GroupSeries(ids: ["a"], names: ["A"])
        for index in 0..<5 {
            covered.oneMinute.append(minute(now - Int64(4 - index) * GroupSeriesCodec.minuteMs, []))
        }
        let full = GroupSeriesCodec.coverage(
            series: covered,
            query: GroupCoverageQuery(sinceMs: covered.oneMinute[0].timestampMs, nowMs: covered.oneMinute[4].timestampMs)
        )
        XCTAssertEqual(full.status, "full")
        XCTAssertNil(full.reason)
        XCTAssertEqual(full.sampleCount, 5)
        XCTAssertEqual(full.resolution, "1m")

        let shortened = GroupSeriesCodec.coverage(
            series: covered,
            query: GroupCoverageQuery(
                sinceMs: covered.oneMinute[0].timestampMs - 60 * GroupSeriesCodec.minuteMs,
                nowMs: covered.oneMinute[4].timestampMs
            )
        )
        XCTAssertEqual(shortened.status, "partial")
        XCTAssertEqual(shortened.reason, "short")

        var gapped = covered
        gapped.oneMinute.append(minute(covered.oneMinute[4].timestampMs + 3 * GroupSeriesCodec.minuteMs, []))
        let gap = GroupSeriesCodec.coverage(
            series: gapped,
            query: GroupCoverageQuery(sinceMs: gapped.oneMinute[0].timestampMs, nowMs: gapped.oneMinute[5].timestampMs)
        )
        XCTAssertEqual(gap.status, "partial")
        XCTAssertEqual(gap.reason, "gap")

        let week = GroupSeriesCodec.coverage(
            series: covered,
            query: GroupCoverageQuery(
                sinceMs: covered.oneMinute[4].timestampMs - 6 * GroupSeriesCodec.dayMs,
                nowMs: covered.oneMinute[4].timestampMs
            )
        )
        XCTAssertEqual(week.resolution, "5m")
        XCTAssertEqual(week.status, "partial")
        let fiveOnly = GroupSeriesCodec.coverage(
            series: covered,
            query: GroupCoverageQuery(
                oneMinuteEnabled: false,
                sinceMs: covered.oneMinute[0].timestampMs,
                nowMs: covered.oneMinute[4].timestampMs
            )
        )
        XCTAssertEqual(fiveOnly.resolution, "5m")
    }

    func testFullSeriesStaysInsideTheDiskBudget() throws {
        let data = try XCTUnwrap(GroupSeriesCodec.encode(GroupSeriesFiles.sized(oneCount: 1440, fiveCount: 2016, entriesPerSample: 40)))
        XCTAssertEqual(data.count, 1_833_680)
        XCTAssertLessThanOrEqual(data.count, 3 * 1024 * 1024)
        XCTAssertLessThan(data.count + GroupSeriesCodec.hostHistoryFullBytes, 8 * 1024 * 1024)
        let decoded = try XCTUnwrap(GroupSeriesCodec.decode(data))
        XCTAssertEqual(decoded.oneMinute.count, 1440)
        XCTAssertEqual(decoded.fiveMinute.count, 2016)
        XCTAssertEqual(decoded.oneMinute.last?.entries.count, 40)
        let host = HistorySample(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            usedBytes: 1,
            totalBytes: 2,
            swapUsed: 0,
            swapTotal: 0,
            cpuPercent: 1,
            pressure: .normal
        )
        let history = HistoryCodec.encode(
            one: Array(repeating: host, count: 1440),
            five: Array(repeating: host, count: 2016)
        )
        XCTAssertEqual(history.count, GroupSeriesCodec.hostHistoryFullBytes)
    }

    private func obs(_ id: String, _ memory: UInt64, _ cpu: Double?) -> GroupObservation {
        GroupObservation(id: id, name: id, memoryBytes: memory, cpuPercent: cpu)
    }

    private func ids(_ groups: [GroupObservation]) -> [String] {
        groups.map(\.id)
    }

    private func entry(_ id: Int, _ memory: UInt64, _ centi: Int, _ valid: Bool) -> GroupEntry {
        GroupEntry(idIndex: id, memoryBytes: memory, cpuCenti: centi, cpuValid: valid)
    }

    private func minute(_ timestamp: Int64, _ entries: [GroupEntry]) -> GroupSample {
        GroupSample(timestampMs: timestamp, entries: entries)
    }
}
