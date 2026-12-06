import XCTest
@testable import MemtreeCore

final class SeriesAnalysisTests: XCTestCase {
    private let mb = UInt64(1024 * 1024)
    private let start: Int64 = 1_700_000_000_000
    private let version = SupportVersion.short

    func testLeakKeepsAGentleRiseAndDropsJumpOscillationAndShortPresence() {
        let report = SeriesAnalysis.leak(
            series: leakSeries(),
            host: flatHost(count: 13),
            query: query(since: start, now: start + 12 * minute),
            count: 10
        )
        XCTAssertEqual(report.coverage.resolution, "1m")
        XCTAssertEqual(report.coverage.status, "full")
        XCTAssertNil(report.note)
        XCTAssertEqual(report.suspects.map(\.id), ["app:browser", "app:editor"])
        let browser = report.suspects[0]
        XCTAssertEqual(browser.name, "Browser")
        XCTAssertEqual(browser.memoryBytesStart, 100 * mb)
        XCTAssertEqual(browser.memoryBytesEnd, 100 * mb + 84_000_000)
        XCTAssertEqual(browser.memoryDelta, 84_000_000)
        XCTAssertEqual(browser.slopeBytesPerHour, 420_000_000)
        XCTAssertEqual(browser.monotonicShare, 1)
        XCTAssertEqual(browser.spearmanRho, 1)
        XCTAssertEqual(browser.confidence, "high")
        XCTAssertEqual(browser.sampleCount, 13)
        XCTAssertEqual(report.suspects[1].slopeBytesPerHour, 360_000_000)
        XCTAssertEqual(report.suspects[1].confidence, "high")
    }

    func testElevenSampleLineIsNotAHighConfidenceLeak() {
        let samples = (0..<11).map { index in
            sample(start + Int64(index) * minute, [(0, 100 * mb + UInt64(index) * 8_000_000, 0, false)])
        }
        let series = GroupSeries(ids: ["app:brief"], names: ["Brief"], oneMinute: samples)
        let report = SeriesAnalysis.leak(
            series: series,
            host: .init(),
            query: query(since: start, now: start + 10 * minute),
            count: 0
        )
        XCTAssertTrue(report.suspects.isEmpty)
        XCTAssertEqual(report.coverage.status, "full")
        XCTAssertNil(report.note)
    }

    func testFiveMinuteRingIsUsedWhenOneMinuteSamplesAreAbsent() {
        var rows: [GroupSample] = []
        var partial: [GroupSample] = []
        for index in 0..<8 {
            let stamp = start + Int64(index) * GroupSeriesCodec.fiveMs
            rows.append(sample(stamp, [(0, 100 * mb + UInt64(index) * 10 * mb, 0, false)]))
            if index < 5 {
                partial.append(sample(stamp, [(1, 50 * mb + UInt64(index) * 40 * mb, 0, false)]))
            }
        }
        let combined = (0..<8).map { index in
            GroupSample(
                timestampMs: rows[index].timestampMs,
                entries: rows[index].entries + (index < 5 ? partial[index].entries : [])
            )
        }
        let series = GroupSeries(
            ids: ["app:steady", "app:brief"],
            names: ["Steady", "Brief"],
            fiveMinute: combined
        )
        let report = SeriesAnalysis.leak(
            series: series,
            host: flatHost(count: 8, step: GroupSeriesCodec.fiveMs),
            query: query(since: start, now: start + 7 * GroupSeriesCodec.fiveMs),
            count: 0
        )
        XCTAssertEqual(report.coverage.resolution, "5m")
        XCTAssertEqual(report.suspects.map(\.id), ["app:steady"])
        XCTAssertEqual(report.suspects[0].confidence, "high")
        XCTAssertEqual(report.suspects[0].sampleCount, 8)
    }

    func testShortHistoryNoteAndHostRiseNote() {
        let tail = start + GroupSeriesCodec.dayMs
        let short = GroupSeries(ids: ["app:browser"], names: ["Browser"], oneMinute: [
            sample(tail - minute, [(0, 100 * mb, 0, false)]),
            sample(tail, [(0, 400 * mb, 0, false)])
        ])
        let shortReport = SeriesAnalysis.leak(
            series: short,
            host: .init(),
            query: query(since: tail - GroupSeriesCodec.dayMs, now: tail),
            count: 10
        )
        XCTAssertTrue(shortReport.suspects.isEmpty)
        XCTAssertEqual(shortReport.coverage.reason, "short")
        XCTAssertEqual(shortReport.note, SeriesAnalysis.shortHistoryNote)

        let report = SeriesAnalysis.leak(
            series: oscillationSeries(),
            host: SeriesHostRings(oneMinute: [
                host(start, used: 4 * gb),
                host(start + 12 * minute, used: 4 * gb + 200 * mb)
            ]),
            query: query(since: start, now: start + 12 * minute),
            count: 10
        )
        XCTAssertEqual(report.coverage.status, "full")
        XCTAssertTrue(report.suspects.isEmpty)
        XCTAssertEqual(report.note, SeriesAnalysis.hostRiseNote)
    }

    func testDiffAppearedAndDisappearedDoNotUseZero() {
        let report = SeriesAnalysis.diff(
            series: diffSeries(),
            query: query(since: start, now: start + 2 * minute),
            sort: .memory,
            count: 20
        )
        XCTAssertEqual(report.groups.map(\.id), ["app:editor", "app:browser", "app:mail", "app:player"])
        let editor = report.groups[0]
        XCTAssertEqual(editor.memoryDelta, -400 * Int64(mb))
        XCTAssertFalse(editor.appeared)
        XCTAssertFalse(editor.disappeared)
        let player = report.groups[3]
        XCTAssertNil(player.memoryBytesBefore)
        XCTAssertNil(player.memoryDelta)
        XCTAssertNil(player.cpuPercentBefore)
        XCTAssertNil(player.cpuDelta)
        XCTAssertEqual(player.memoryBytesAfter, 80 * mb)
        XCTAssertTrue(player.appeared)
        XCTAssertFalse(player.disappeared)
        let mail = report.groups[2]
        XCTAssertNil(mail.memoryBytesAfter)
        XCTAssertNil(mail.memoryDelta)
        XCTAssertTrue(mail.disappeared)
        XCTAssertFalse(mail.appeared)
        XCTAssertEqual(report.count, 20)
        XCTAssertEqual(report.coverage.status, "full")

        let cpu = SeriesAnalysis.diff(
            series: diffSeries(),
            query: query(since: start, now: start + 2 * minute),
            sort: .cpu,
            count: 1
        )
        XCTAssertEqual(cpu.groups.map(\.id), ["app:browser"])
        XCTAssertEqual(cpu.groups[0].cpuDelta ?? 0, 2.5, accuracy: 0.001)
    }

    func testEmptyDiffIsSuccessWithAShortNote() {
        let report = SeriesAnalysis.diff(
            series: nil,
            query: GroupCoverageQuery(missing: true, sinceMs: start, nowMs: start + minute),
            sort: .memory,
            count: 20
        )
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.coverage.status, "none")
        XCTAssertEqual(report.coverage.reason, "missing")
        XCTAssertNil(report.fromMs)
        XCTAssertEqual(report.note, SeriesAnalysis.shortHistoryNote)
    }

    func testSpikeAttributesTheHostJumpAndLeavesTheRemainder() {
        let report = SeriesAnalysis.spike(
            series: spikeSeries(),
            host: spikeHost(),
            query: query(since: start, now: start + 19 * minute),
            count: 10
        )
        XCTAssertEqual(report.coverage.resolution, "1m")
        XCTAssertEqual(report.events.map(\.metric), [.cpu, .memory])
        let cpu = report.events[0]
        XCTAssertEqual(cpu.timestampMs, start + 10 * minute)
        XCTAssertEqual(cpu.beforeCPU ?? 0, 10, accuracy: 0.001)
        XCTAssertEqual(cpu.afterCPU ?? 0, 80, accuracy: 0.001)
        XCTAssertEqual(cpu.deltaCPU ?? 0, 70, accuracy: 0.001)
        XCTAssertEqual(cpu.groups.map(\.id), ["app:browser"])
        XCTAssertEqual(cpu.groups[0].cpuDelta ?? 0, 38, accuracy: 0.001)
        XCTAssertEqual(cpu.unexplainedCPU ?? 0, 32, accuracy: 0.001)
        XCTAssertNil(cpu.unexplainedBytes)
        let memory = report.events[1]
        XCTAssertEqual(memory.timestampMs, start + 16 * minute)
        XCTAssertEqual(memory.beforeBytes, 4 * gb)
        XCTAssertEqual(memory.afterBytes, 4 * gb + 1536 * mb)
        XCTAssertEqual(memory.deltaBytes, Int64(1536 * mb))
        XCTAssertEqual(memory.groups.map(\.id), ["app:browser"])
        XCTAssertEqual(memory.groups[0].memoryDelta, Int64(1200 * mb))
        XCTAssertEqual(memory.unexplainedBytes, Int64(336 * mb))
        XCTAssertNil(memory.unexplainedCPU)
        XCTAssertFalse(report.events.contains { $0.timestampMs == start + 8 * minute })
    }

    func testSpikeMergesAPlateauOntoItsFirstPeak() {
        var hosts: [SeriesHostSample] = (0..<15).map { host(start + Int64($0) * minute, used: 4 * gb) }
        hosts.append(contentsOf: (15...17).map { host(start + Int64($0) * minute, used: 6 * gb) })
        let report = SeriesAnalysis.spike(
            series: nil,
            host: SeriesHostRings(oneMinute: hosts),
            query: GroupCoverageQuery(missing: true, sinceMs: start, nowMs: start + 17 * minute),
            count: 0
        )
        XCTAssertEqual(report.events.count, 1)
        XCTAssertEqual(report.events[0].timestampMs, start + 15 * minute)
        XCTAssertEqual(report.events[0].deltaBytes, Int64(2 * gb))
        XCTAssertTrue(report.events[0].groups.isEmpty)
        XCTAssertEqual(report.events[0].unexplainedBytes, Int64(2 * gb))
    }

    func testSpikeMergeKeepsTheSampleWithTheLargestAfter() {
        var hosts: [SeriesHostSample] = (0..<15).map { host(start + Int64($0) * minute, used: 4 * gb) }
        hosts.append(host(start + 15 * minute, used: 6 * gb))
        hosts.append(host(start + 17 * minute, used: 7 * gb))
        let report = SeriesAnalysis.spike(
            series: nil,
            host: SeriesHostRings(oneMinute: hosts),
            query: GroupCoverageQuery(missing: true, sinceMs: start, nowMs: start + 17 * minute),
            count: 10
        )
        XCTAssertEqual(report.events.count, 1)
        XCTAssertEqual(report.events[0].timestampMs, start + 17 * minute)
        XCTAssertEqual(report.events[0].beforeBytes, 4 * gb)
        XCTAssertEqual(report.events[0].afterBytes, 7 * gb)
        XCTAssertEqual(report.events[0].deltaBytes, Int64(3 * gb))
    }

    func testParserAcceptsScenarioCommands() throws {
        let clock = Date(timeIntervalSince1970: 10_000)
        let diff = try CLIParser.parse(["memtree", "--json", "diff", "--cpu", "--count", "0", "--since", "30m"], now: clock)
        XCTAssertEqual(diff.command, .diff(count: 0, sort: .cpu, since: clock.addingTimeInterval(-1800)))
        XCTAssertTrue(diff.json)
        let leak = try CLIParser.parse(["memtree", "leak"])
        XCTAssertEqual(leak.command, .leak(count: nil, since: nil))
        let spike = try CLIParser.parse(["memtree", "spike", "--since", "6h", "--count", "3"], now: clock)
        XCTAssertEqual(spike.command, .spike(count: 3, since: clock.addingTimeInterval(-6 * 3600)))
        XCTAssertTrue(CLIHelp.text.contains("memtree diff"))
        XCTAssertTrue(CLIHelp.text.contains("memtree leak"))
        XCTAssertTrue(CLIHelp.text.contains("memtree spike"))
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "diff", "--limit", "10"]))
        XCTAssertEqual(CLIParser.jsonCommandName(["memtree", "--json", "leak", "--count"]), "leak")
    }

    func testDiffCommandReadsGroupsFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let series = GroupSeries(ids: ["app:browser"], names: ["Browser"], oneMinute: [
            sample(start, [(0, 100 * mb, 100, true)]),
            sample(start + minute, [(0, 180 * mb, 100, true)])
        ])
        let bytes = try XCTUnwrap(GroupSeriesCodec.encode(series))
        try bytes.write(to: directory.appendingPathComponent("groups.bin"))
        let now = Date(timeIntervalSince1970: Double(start + minute) / 1000)
        let invocation = try CLIParser.parse(["memtree", "--json", "diff", "--since", "5m"], now: now)
        let result = CLIRunner.execute(invocation, historyDirectory: directory, version: version, now: now)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.stderr, "")
        let data = try jsonData(result.stdout)
        XCTAssertEqual(data["command"] as? String, "diff")
        XCTAssertEqual(data["ok"] as? Bool, true)
        let body = try XCTUnwrap(data["data"] as? [String: Any])
        XCTAssertEqual(body["count"] as? Int, 20)
        XCTAssertEqual(body["sort"] as? String, "memory")
        let groups = try XCTUnwrap(body["groups"] as? [[String: Any]])
        XCTAssertEqual(groups.first?["name"] as? String, "Browser")
        XCTAssertEqual(groups.first?["memoryDelta"] as? Int, Int(80 * mb))
        XCTAssertEqual(groups.first?["appeared"] as? Bool, false)
        let text = CLIRunner.execute(
            try CLIParser.parse(["memtree", "diff", "--since", "5m"], now: now),
            historyDirectory: directory,
            version: version,
            now: now
        )
        XCTAssertTrue(text.stdout.contains("Browser"))
        XCTAssertTrue(text.stdout.contains("+80MB"))
    }

    func testJSONGoldenFiles() throws {
        let now = Date(timeIntervalSince1970: 1_764_470_661)
        try assertGolden("diff.json", SeriesFormat.diffJSON(diffReport(), toolVersion: version, now: now))
        try assertGolden("leak.json", SeriesFormat.leakJSON(leakReport(), toolVersion: version, now: now))
        try assertGolden("spike.json", SeriesFormat.spikeJSON(spikeReport(), toolVersion: version, now: now))
    }

    private func diffReport() -> DiffReport {
        SeriesAnalysis.diff(
            series: diffSeries(),
            query: query(since: start, now: start + 2 * minute),
            sort: .memory,
            count: 20
        )
    }

    private func leakReport() -> LeakReport {
        SeriesAnalysis.leak(
            series: leakSeries(),
            host: flatHost(count: 13),
            query: query(since: start, now: start + 12 * minute),
            count: 10
        )
    }

    private func spikeReport() -> SpikeReport {
        SeriesAnalysis.spike(
            series: spikeSeries(),
            host: spikeHost(),
            query: query(since: start, now: start + 19 * minute),
            count: 10
        )
    }

    private func assertGolden(_ name: String, _ actual: String) throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent(name)
        let expected = try String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(actual, expected)
    }

    private func leakSeries() -> GroupSeries {
        let oscillation = [100, 500, 110, 490, 120, 480, 130, 470, 140, 460, 150, 450, 164]
        let samples = (0..<13).map { index -> GroupSample in
            let browser = 100 * mb + UInt64(index) * 7_000_000
            let editor = 100 * mb + UInt64(index) * 6_000_000
            let mail = index < 12 ? 100 * mb : 100 * mb + 200 * mb
            var entries = [
                GroupEntry(idIndex: 0, memoryBytes: browser, cpuCenti: 0, cpuValid: false),
                GroupEntry(idIndex: 1, memoryBytes: editor, cpuCenti: 0, cpuValid: false),
                GroupEntry(idIndex: 2, memoryBytes: mail, cpuCenti: 0, cpuValid: false),
                GroupEntry(idIndex: 3, memoryBytes: UInt64(oscillation[index]) * mb, cpuCenti: 0, cpuValid: false)
            ]
            if index == 0 || index == 12 {
                entries.append(GroupEntry(idIndex: 4, memoryBytes: index == 0 ? 100 * mb : 400 * mb, cpuCenti: 0, cpuValid: false))
            }
            return sample(start + Int64(index) * minute, entries)
        }
        return GroupSeries(
            ids: ["app:browser", "app:editor", "app:mail", "app:player", "app:notes"],
            names: ["Browser", "Editor", "Mail", "Player", "Notes"],
            oneMinute: samples
        )
    }

    private func oscillationSeries() -> GroupSeries {
        let oscillation = [100, 500, 110, 490, 120, 480, 130, 470, 140, 460, 150, 450, 164]
        let samples = oscillation.enumerated().map { index, value in
            sample(start + Int64(index) * minute, [(0, UInt64(value) * mb, 0, false)])
        }
        return GroupSeries(ids: ["app:player"], names: ["Player"], oneMinute: samples)
    }

    private func diffSeries() -> GroupSeries {
        GroupSeries(
            ids: ["app:editor", "app:browser", "app:mail", "app:player"],
            names: ["Editor", "Browser", "Mail", "Player"],
            oneMinute: [
                sample(start, [
                    (0, 500 * mb, 100, true),
                    (1, 200 * mb, 1000, true),
                    (2, 40 * mb, 0, false)
                ]),
                sample(start + minute, [(0, 400 * mb, 100, true)]),
                sample(start + 2 * minute, [
                    (0, 100 * mb, 100, true),
                    (1, 300 * mb, 1250, true),
                    (3, 80 * mb, 400, true)
                ])
            ]
        )
    }

    private func spikeSeries() -> GroupSeries {
        let samples = (0..<20).map { index -> GroupSample in
            let memory = index == 16 ? gb + 1200 * mb : gb
            let cpu = index == 10 ? 4000 : 200
            return sample(start + Int64(index) * minute, [(0, memory, cpu, true)])
        }
        return GroupSeries(ids: ["app:browser"], names: ["Browser"], oneMinute: samples)
    }

    private func spikeHost() -> SeriesHostRings {
        let samples = (0..<20).map { index -> SeriesHostSample in
            let used = index == 16 ? 4 * gb + 1536 * mb : 4 * gb
            let cpu: Double? = index == 8 ? nil : (index == 10 ? 80 : 10)
            return host(start + Int64(index) * minute, used: used, cpu: cpu)
        }
        return SeriesHostRings(oneMinute: samples)
    }

    private func flatHost(count: Int, step: Int64 = 60_000) -> SeriesHostRings {
        SeriesHostRings(oneMinute: (0..<count).map { host(start + Int64($0) * step, used: 4 * gb) })
    }

    private func query(since: Int64, now: Int64) -> GroupCoverageQuery {
        GroupCoverageQuery(oneMinuteEnabled: true, sinceMs: since, nowMs: now)
    }

    private func sample(_ timestamp: Int64, _ rows: [(Int, UInt64, Int, Bool)]) -> GroupSample {
        GroupSample(timestampMs: timestamp, entries: rows.map {
            GroupEntry(idIndex: $0.0, memoryBytes: $0.1, cpuCenti: $0.2, cpuValid: $0.3)
        })
    }

    private func sample(_ timestamp: Int64, _ entries: [GroupEntry]) -> GroupSample {
        GroupSample(timestampMs: timestamp, entries: entries)
    }

    private func host(_ timestamp: Int64, used: UInt64, cpu: Double? = 10) -> SeriesHostSample {
        SeriesHostSample(timestampMs: timestamp, usedBytes: used, totalBytes: 8 * gb, cpuPercent: cpu)
    }

    private var minute: Int64 { 60_000 }
    private var gb: UInt64 { 1024 * mb }

    private func jsonData(_ text: String) throws -> [String: Any] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let object = try JSONSerialization.jsonObject(with: Data(trimmed.utf8))
        return try XCTUnwrap(object as? [String: Any])
    }
}
