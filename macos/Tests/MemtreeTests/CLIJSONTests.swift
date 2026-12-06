import XCTest
@testable import MemtreeCore

final class CLIJSONContractTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_764_470_661)
    private let version = SupportVersion.short

    func testStatusEnvelopeUsesBytesAndNullCPU() throws {
        let snapshot = host(cpu: nil, used: 40, total: 100, percent: 40)
        let object = try decode(StatusFormat.json(snapshot, toolVersion: version, now: now))
        try assertEnvelope(object, command: "status", ok: true)
        let data = try data(object)
        XCTAssertEqual(data["usedMetric"] as? String, "app_wired_compressed")
        XCTAssertEqual(data["usedBytes"] as? Int, 40)
        XCTAssertEqual(data["percent"] as? Int, 40)
        XCTAssertTrue(data["cpuPercent"] is NSNull)
        XCTAssertEqual(data["capturedAt"] as? String, CLIJSON.iso(snapshot.capturedAt))
        XCTAssertFalse(try encode(data).contains("GB"))
        XCTAssertNil(object["error"])
    }

    func testTopCountKeepsOtherWithoutMembersAndCountZeroDropsIt() throws {
        let groups = (1...22).map { index in
            processGroup(id: "app:\(index)", name: "App \(index)", footprint: UInt64(index) * 1_000, members: [
                member(pid: Int32(1000 + index), name: "App \(index)", footprint: UInt64(index) * 1_000)
            ])
        }
        let limited = try decode(TopFormat.json(groups: groups, sort: .memory, count: 20, toolVersion: version, now: now))
        try assertEnvelope(limited, command: "top", ok: true)
        let limitedData = try data(limited)
        XCTAssertEqual(limitedData["count"] as? Int, 20)
        XCTAssertEqual(limitedData["totalGroups"] as? Int, 22)
        XCTAssertEqual(limitedData["memoryMetric"] as? String, "phys_footprint")
        let rows = try XCTUnwrap(limitedData["groups"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 21)
        XCTAssertEqual(rows.first?["name"] as? String, "App 22")
        XCTAssertEqual(rows.first?["rank"] as? Int, 1)
        XCTAssertEqual(rows.first?["isOther"] as? Bool, false)
        XCTAssertEqual(rows.first?["memoryBytes"] as? Int, 22_000)
        XCTAssertNil(rows.first?["members"])
        XCTAssertNil(rows.first?["footprint"])
        let other = rows.last
        XCTAssertEqual(other?["isOther"] as? Bool, true)
        XCTAssertEqual(other?["id"] as? String, "other")
        XCTAssertEqual(other?["memoryBytes"] as? Int, 1_000 + 2_000)
        XCTAssertNil(other?["members"])
        let whole = try data(try decode(TopFormat.json(groups: groups, sort: .memory, count: 0, toolVersion: version, now: now)))
        let allRows = try XCTUnwrap(whole["groups"] as? [[String: Any]])
        XCTAssertEqual(whole["count"] as? Int, 0)
        XCTAssertEqual(allRows.count, 22)
        XCTAssertFalse(allRows.contains { ($0["isOther"] as? Bool) == true })
        let withMembers = try data(try decode(TopFormat.json(
            groups: groups, sort: .memory, count: 1, includeMembers: true, toolVersion: version, now: now
        )))
        let first = try XCTUnwrap((withMembers["groups"] as? [[String: Any]])?.first)
        let members = try XCTUnwrap(first["members"] as? [[String: Any]])
        XCTAssertEqual(members.first?["memoryBytes"] as? Int, 22_000)
        XCTAssertNil(members.first?["footprint"])
        XCTAssertTrue(members.first?["startedAt"] is NSNull)
    }

    func testGroupMembersUseISOTimeAndStayUntruncatedUntilCount() throws {
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let group = processGroup(id: "app:cursor", name: "Cursor", footprint: 300, members: [
            member(pid: 990001, name: "big", footprint: 200, startedAt: started),
            member(pid: 990002, name: "small", footprint: 100, startedAt: nil)
        ])
        let all = try data(try decode(GroupDetail.json(group: group, sort: .memory, toolVersion: version, now: now)))
        XCTAssertEqual(all["count"] as? Int, 0)
        XCTAssertEqual(all["memoryBytes"] as? Int, 300)
        XCTAssertEqual(all["memoryMetric"] as? String, "phys_footprint")
        let members = try XCTUnwrap(all["members"] as? [[String: Any]])
        XCTAssertEqual(members.count, 2)
        XCTAssertEqual(members.first?["memoryBytes"] as? Int, 200)
        XCTAssertEqual(members.first?["startedAt"] as? String, CLIJSON.iso(started))
        XCTAssertTrue(members.last?["startedAt"] is NSNull)
        XCTAssertNil(members.first?["footprint"])
        let limited = try data(try decode(GroupDetail.json(group: group, sort: .memory, count: 1, toolVersion: version, now: now)))
        XCTAssertEqual((limited["members"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(limited["count"] as? Int, 1)
    }

    func testHistoryCountAndSinceApplyInOrder() throws {
        let samples = (0..<100).map { index in
            historySample(seconds: Double(index) * 60, used: UInt64(index), cpu: index == 3 ? nil : 1.5)
        }
        let text = HistoryFormat.text(samples: samples, bucket: .oneMinute)
        XCTAssertEqual(text.split(separator: "\n").count, 61)
        let defaults = try data(try decode(HistoryFormat.json(samples: samples, bucket: .oneMinute, toolVersion: version, now: now)))
        XCTAssertEqual(defaults["count"] as? Int, 60)
        XCTAssertEqual(defaults["storedCount"] as? Int, 100)
        XCTAssertEqual(defaults["returnedCount"] as? Int, 60)
        XCTAssertEqual(defaults["memoryMetric"] as? String, "app_wired_compressed")
        XCTAssertNil(defaults["since"])
        let rows = try XCTUnwrap(defaults["samples"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["usedBytes"] as? Int, 40)
        XCTAssertEqual(rows.last?["usedBytes"] as? Int, 99)
        XCTAssertEqual(rows.first?["cpuPercent"] as? Double, 1.5)
        let since = Date(timeIntervalSince1970: 90 * 60)
        let window = try data(try decode(HistoryFormat.json(
            samples: samples, bucket: .oneMinute, count: 60, since: since, toolVersion: version, now: now
        )))
        XCTAssertEqual(window["storedCount"] as? Int, 100)
        XCTAssertEqual(window["returnedCount"] as? Int, 10)
        XCTAssertEqual(window["since"] as? String, CLIJSON.iso(since))
        XCTAssertEqual((window["samples"] as? [[String: Any]])?.first?["usedBytes"] as? Int, 90)
        let capped = try data(try decode(HistoryFormat.json(
            samples: samples, bucket: .oneMinute, count: 3, since: since, toolVersion: version, now: now
        )))
        let cappedRows = try XCTUnwrap(capped["samples"] as? [[String: Any]])
        XCTAssertEqual(cappedRows.map { $0["usedBytes"] as? Int }, [97, 98, 99])
        let everything = try data(try decode(HistoryFormat.json(
            samples: samples, bucket: .oneMinute, count: 0, since: since, toolVersion: version, now: now
        )))
        XCTAssertEqual(everything["count"] as? Int, 0)
        XCTAssertEqual(everything["returnedCount"] as? Int, 10)
        let quiet = samples[3]
        let nullCPU = try data(try decode(HistoryFormat.json(
            samples: [quiet], bucket: .oneMinute, count: 0, toolVersion: version, now: now
        )))
        XCTAssertTrue(((nullCPU["samples"] as? [[String: Any]])?.first)?["cpuPercent"] is NSNull)
        let future = Date(timeIntervalSince1970: 10_000_000)
        let emptyWindow = HistoryFormat.text(samples: samples, bucket: .oneMinute, count: 60, since: future)
        XCTAssertTrue(emptyWindow.contains("No samples in that window."))
    }

    func testRunnerHistoryUsesTheSameCount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = HistoryStore(directory: directory)
        for index in 0..<80 {
            store.record(historySample(seconds: Double(index) * 60, used: UInt64(index)), minimumInterval: 0)
        }
        let result = CLIRunner.execute(
            CLIInvocation(json: true, command: .history(bucket: .oneMinute, count: nil, since: nil)),
            historyDirectory: directory,
            version: version,
            now: now
        )
        let object = try decode(result.stdout)
        try assertEnvelope(object, command: "history", ok: true)
        let payload = try data(object)
        XCTAssertEqual(payload["storedCount"] as? Int, 80)
        XCTAssertEqual(payload["returnedCount"] as? Int, 60)
        XCTAssertEqual(result.code, 0)
    }

    func testFindReportsCurrentMatchesWithoutATrend() throws {
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let cursor = processGroup(id: "app:cursor", name: "Cursor", footprint: 500, cpu: 3.2, members: [
            member(pid: 42, name: "Cursor Helper", footprint: 400, cpu: 1, startedAt: started, path: "/Applications/Cursor.app/Contents/MacOS/Cursor")
        ])
        let other = processGroup(id: "app:mail", name: "Mail", footprint: 50, members: [
            member(pid: 7, name: "Mail", footprint: 50)
        ])
        let found = FindFormat.result(
            groups: [other, cursor], query: "cursor", count: 20, sort: .memory, json: true, toolVersion: version, now: now
        )
        XCTAssertEqual(found.code, 0)
        let object = try decode(found.stdout)
        try assertEnvelope(object, command: "find", ok: true)
        let payload = try data(object)
        XCTAssertEqual(payload["query"] as? String, "cursor")
        XCTAssertEqual(payload["count"] as? Int, 20)
        XCTAssertEqual(payload["memoryMetric"] as? String, "phys_footprint")
        let matches = try XCTUnwrap(payload["matches"] as? [[String: Any]])
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches[0]["kind"] as? String, "group")
        XCTAssertEqual(matches[0]["memoryBytes"] as? Int, 500)
        XCTAssertEqual(matches[0]["trendAvailable"] as? Bool, false)
        XCTAssertTrue(matches[0]["trend"] is NSNull)
        let coverage = try XCTUnwrap(payload["coverage"] as? [String: Any])
        XCTAssertEqual(coverage["status"] as? String, "none")
        XCTAssertEqual(coverage["reason"] as? String, "missing")
        XCTAssertEqual(coverage["resolution"] as? String, "5m")
        XCTAssertEqual(coverage["sampleCount"] as? Int, 0)
        XCTAssertNil(matches[0]["pid"])
        XCTAssertEqual(matches[1]["kind"] as? String, "process")
        XCTAssertEqual(matches[1]["pid"] as? Int, 42)
        XCTAssertEqual(matches[1]["id"] as? String, "pid:42")
        XCTAssertEqual(matches[1]["groupName"] as? String, "Cursor")
        XCTAssertEqual(matches[1]["startedAt"] as? String, CLIJSON.iso(started))
        XCTAssertNil(matches[1]["path"])
        let byPID = FindFormat.result(
            groups: [cursor], query: "42", count: 0, sort: .memory, json: true, toolVersion: version, now: now
        )
        let pidMatches = try XCTUnwrap((try data(try decode(byPID.stdout))["matches"] as? [[String: Any]]))
        XCTAssertEqual(pidMatches.map { $0["kind"] as? String }, ["group", "process"])
        let missing = FindFormat.result(
            groups: [cursor], query: "missing", count: 20, sort: .memory, json: true, toolVersion: version, now: now
        )
        XCTAssertEqual(missing.code, 1)
        let error = try decode(missing.stdout)
        XCTAssertEqual(error["ok"] as? Bool, false)
        XCTAssertNil(error["data"])
        XCTAssertEqual((error["error"] as? [String: Any])?["code"] as? String, "not_found")
    }

    func testFindTrendUsesFiveMinuteSamplesAndHidesAShortBuffer() throws {
        let cursor = processGroup(id: "app:cursor", name: "Cursor", footprint: 500, cpu: 3.2, members: [
            member(pid: 42, name: "Cursor Helper", footprint: 400, cpu: 1, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        ])
        let sinceMs = Int64(now.timeIntervalSince1970 - 900) * 1000
        let centi = [150, 160, 0, 320]
        let valid = [true, true, false, true]
        var series = GroupSeries(ids: ["app:cursor"], names: ["Cursor"])
        for index in 0..<4 {
            series.fiveMinute.append(GroupSample(timestampMs: sinceMs + Int64(index) * 300_000, entries: [
                GroupEntry(
                    idIndex: 0,
                    memoryBytes: UInt64(1000 + index * 100),
                    cpuCenti: centi[index],
                    cpuValid: valid[index]
                )
            ]))
        }
        let loaded = GroupSeriesLoad(series: series, missing: false, corrupt: false)
        let found = FindFormat.result(
            groups: [cursor],
            query: "cursor",
            count: 20,
            sort: .memory,
            json: true,
            toolVersion: version,
            now: now,
            since: now.addingTimeInterval(-900),
            series: loaded
        )
        let payload = try data(try decode(found.stdout))
        let coverage = try XCTUnwrap(payload["coverage"] as? [String: Any])
        XCTAssertEqual(coverage["status"] as? String, "full")
        XCTAssertEqual(coverage["resolution"] as? String, "5m")
        XCTAssertEqual(coverage["sampleCount"] as? Int, 4)
        XCTAssertEqual(coverage["reason"] as? NSNull, NSNull())
        let matches = try XCTUnwrap(payload["matches"] as? [[String: Any]])
        XCTAssertEqual(matches[0]["trendAvailable"] as? Bool, true)
        let trend = try XCTUnwrap(matches[0]["trend"] as? [String: Any])
        XCTAssertEqual(trend["since"] as? String, "2025-11-30T02:29:21Z")
        let points = try XCTUnwrap(trend["points"] as? [[String: Any]])
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points[0]["memoryBytes"] as? Int, 1000)
        XCTAssertEqual(points[0]["cpuPercent"] as? Double, 1.5)
        XCTAssertTrue(points[2]["cpuPercent"] is NSNull)
        XCTAssertEqual(points[3]["cpuPercent"] as? Double, 3.2)
        XCTAssertEqual(matches[1]["trendAvailable"] as? Bool, false)
        XCTAssertTrue(matches[1]["trend"] is NSNull)

        let recent = GroupSeries(
            ids: ["app:cursor"],
            names: ["Cursor"],
            fiveMinute: [GroupSample(timestampMs: Int64(now.timeIntervalSince1970) * 1000, entries: [
                GroupEntry(idIndex: 0, memoryBytes: 10, cpuCenti: 100, cpuValid: true)
            ])]
        )
        let short = FindFormat.result(
            groups: [cursor],
            query: "cursor",
            count: 20,
            sort: .memory,
            json: true,
            toolVersion: version,
            now: now,
            series: GroupSeriesLoad(series: recent, missing: false, corrupt: false)
        )
        let shortData = try data(try decode(short.stdout))
        XCTAssertEqual((shortData["coverage"] as? [String: Any])?["reason"] as? String, "short")
        let shortMatches = try XCTUnwrap(shortData["matches"] as? [[String: Any]])
        XCTAssertEqual(shortMatches[0]["trendAvailable"] as? Bool, false)
        XCTAssertTrue(shortMatches[0]["trend"] is NSNull)
        let defaultTrend = try XCTUnwrap(shortMatches[0]["trend"] as? NSNull)
        XCTAssertNotNil(defaultTrend)

        let hourStart = Int64(now.timeIntervalSince1970 - 3600) * 1000
        var hour = GroupSeries(ids: ["app:cursor"], names: ["Cursor"])
        for index in 0..<13 {
            hour.fiveMinute.append(GroupSample(timestampMs: hourStart + Int64(index) * 300_000, entries: [
                GroupEntry(idIndex: 0, memoryBytes: 10, cpuCenti: 100, cpuValid: true)
            ]))
        }
        let implied = FindFormat.result(
            groups: [cursor],
            query: "cursor",
            count: 20,
            sort: .memory,
            json: true,
            toolVersion: version,
            now: now,
            series: GroupSeriesLoad(series: hour, missing: false, corrupt: false)
        )
        let impliedTrend = try XCTUnwrap((try data(try decode(implied.stdout))["matches"] as? [[String: Any]])?.first?["trend"] as? [String: Any])
        XCTAssertEqual(impliedTrend["since"] as? String, "2025-11-30T01:44:21Z")
    }

    func testPressureAddsUnusedBytesAndHistoryPeaks() throws {
        let snapshot = host(cpu: 4, used: 40, total: 100, percent: 40, pressure: .warning)
        let current = try data(try decode(PressureFormat.json(
            snapshot: snapshot, samples: [], since: nil, toolVersion: version, now: now
        )))
        XCTAssertEqual(current["unusedBytes"] as? Int, 60)
        XCTAssertEqual(current["usedMetric"] as? String, "app_wired_compressed")
        XCTAssertEqual(current["pressure"] as? String, "warning")
        XCTAssertNil(current["since"])
        let since = Date(timeIntervalSince1970: 1_000)
        let samples = [
            historySample(seconds: 500, used: 10, pressure: .normal),
            historySample(seconds: 1_500, used: 80, pressure: .warning),
            historySample(seconds: 2_000, used: 70, pressure: .urgent)
        ]
        let window = PressureFormat.samples(oneMinute: samples, fiveMinute: [], since: since)
        XCTAssertEqual(window.map(\.usedBytes), [80, 70])
        let peaked = try data(try decode(PressureFormat.json(
            snapshot: snapshot, samples: window, since: since, toolVersion: version, now: now
        )))
        XCTAssertEqual(peaked["pressurePeak"] as? String, "urgent")
        XCTAssertEqual(peaked["usedPeak"] as? Int, 80)
        XCTAssertEqual(peaked["usedPeakAt"] as? String, CLIJSON.iso(Date(timeIntervalSince1970: 1_500)))
        let none = try data(try decode(PressureFormat.json(
            snapshot: snapshot, samples: [], since: since, toolVersion: version, now: now
        )))
        XCTAssertTrue(none["pressurePeak"] is NSNull)
        XCTAssertTrue(none["usedPeak"] is NSNull)
        XCTAssertEqual(none["since"] as? String, CLIJSON.iso(since))
    }

    func testParserAcceptsCountAndSinceAndRejectsLegacyFlags() throws {
        let counted = try CLIParser.parse(["memtree", "top", "--count", "0", "--include-members"])
        XCTAssertEqual(counted.command, .top(sort: .memory, group: nil, count: 0, includeMembers: true))
        let clock = Date(timeIntervalSince1970: 10_000)
        let history = try CLIParser.parse(
            ["memtree", "history", "--1m", "--since", "1h", "--count", "60"],
            now: clock
        )
        XCTAssertEqual(
            history.command,
            .history(bucket: .oneMinute, count: 60, since: clock.addingTimeInterval(-3_600))
        )
        let absolute = try CLIParser.parse(["memtree", "pressure", "--since", "2026-11-30T00:00:00Z"])
        XCTAssertEqual(absolute.command, .pressure(since: CLIParser.parseSince("2026-11-30T00:00:00Z", now: clock)))
        let find = try CLIParser.parse(["memtree", "--json", "find", "Cursor", "--count", "0"])
        XCTAssertTrue(find.json)
        XCTAssertEqual(find.command, .find(query: "Cursor", count: 0, sort: .memory, since: nil))
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "status", "--count", "1"])) { error in
            XCTAssertEqual(error as? CLIParseError, .optionNotAllowed("--count"))
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "top", "--count", "-1"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidCount("-1"))
        }
        for flag in ["--limit", "--all", "--top", "--limit=10"] {
            XCTAssertThrowsError(try CLIParser.parse(["memtree", "top", flag])) { error in
                XCTAssertEqual(error as? CLIParseError, .rejectedFlag(flag))
            }
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "find"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingFindQuery)
        }
    }

    func testJSONUsageErrorIsAnEnvelopeOnStdout() throws {
        do {
            _ = try CLIParser.parse(["memtree", "--json", "nope"])
            XCTFail("expected a usage error")
        } catch let error as CLIParseError {
            let result = CLIErrors.parseFailure(
                arguments: ["memtree", "--json", "nope"],
                error: error,
                toolVersion: version,
                now: now
            )
            XCTAssertEqual(result.code, 2)
            XCTAssertEqual(result.stderr, "")
            let object = try decode(result.stdout)
            try assertEnvelope(object, command: "unknown", ok: false)
            XCTAssertNil(object["data"])
            let failure = try XCTUnwrap(object["error"] as? [String: Any])
            XCTAssertEqual(failure["code"] as? String, "usage")
            XCTAssertTrue((failure["message"] as? String)?.contains("nope") == true)
        }
        let plain = CLIErrors.parseFailure(
            arguments: ["memtree", "nope"],
            error: .unknownCommand("nope"),
            toolVersion: version,
            now: now
        )
        XCTAssertEqual(plain.code, 2)
        XCTAssertEqual(plain.stdout, "")
        XCTAssertTrue(plain.stderr.contains("Unknown argument: nope"))
        XCTAssertTrue(plain.stderr.contains("Usage:"))
    }

    func testOpenAndHelpJSONUseTheEnvelope() throws {
        let opener = AppLinkOpener { _ in true }
        let opened = CLIRunner.execute(
            CLIInvocation(json: true, command: .open(.treemap(cpu: false))),
            version: version,
            appLinkOpener: opener,
            now: now
        )
        let object = try decode(opened.stdout)
        try assertEnvelope(object, command: "open", ok: true)
        XCTAssertEqual((try data(object))["url"] as? String, "memtree://treemap/mem")
        let help = CLIRunner.execute(CLIInvocation(json: true, command: .help), version: version, now: now)
        let helpObject = try decode(help.stdout)
        try assertEnvelope(helpObject, command: "help", ok: true)
        XCTAssertTrue(((try data(helpObject))["text"] as? String)?.contains("--count") == true)
        XCTAssertTrue(CLIHelp.text.contains("exits 1"))
        XCTAssertTrue(CLIHelp.text.contains("data.status"))
    }

    private func assertEnvelope(
        _ object: [String: Any],
        command: String,
        ok: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(object["schema_version"] as? Int, 1, file: file, line: line)
        XCTAssertEqual(object["tool_version"] as? String, version, file: file, line: line)
        XCTAssertEqual(object["platform"] as? String, "macos", file: file, line: line)
        XCTAssertEqual(object["generated_at"] as? String, CLIJSON.iso(now), file: file, line: line)
        XCTAssertEqual(object["ok"] as? Bool, ok, file: file, line: line)
        XCTAssertEqual(object["command"] as? String, command, file: file, line: line)
        if ok {
            XCTAssertNotNil(object["data"], file: file, line: line)
            XCTAssertNil(object["error"], file: file, line: line)
        }
    }

    private func decode(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any],
            file: file,
            line: line
        )
    }

    private func data(_ object: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(object["data"] as? [String: Any], file: file, line: line)
    }

    private func encode(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object)
        return String(decoding: data, as: UTF8.self)
    }

    private func host(
        cpu: Double?,
        used: UInt64,
        total: UInt64,
        percent: Int,
        pressure: MemoryPressure = .normal
    ) -> HostSnapshot {
        HostSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
            appBytes: 10,
            wiredBytes: 5,
            compressedBytes: 4,
            usedBytes: used,
            totalBytes: total,
            percent: percent,
            pressure: pressure,
            swapUsedBytes: 2,
            swapTotalBytes: 8,
            cpuPercent: cpu
        )
    }

    private func historySample(
        seconds: TimeInterval,
        used: UInt64,
        cpu: Double? = 1,
        pressure: MemoryPressure = .normal
    ) -> HistorySample {
        HistorySample(
            timestamp: Date(timeIntervalSince1970: seconds),
            usedBytes: used,
            totalBytes: 100,
            swapUsed: 1,
            swapTotal: 8,
            cpuPercent: cpu,
            pressure: pressure
        )
    }

    private func processGroup(
        id: String,
        name: String,
        footprint: UInt64,
        cpu: Double? = 0.5,
        members: [GroupMember]
    ) -> ProcessGroup {
        ProcessGroup(
            id: id,
            name: name,
            category: .app,
            footprint: footprint,
            cpuPercent: cpu,
            childCount: members.count,
            pids: members.map(\.pid),
            unreadableCount: 0,
            members: members
        )
    }

    private func member(
        pid: Int32,
        name: String,
        footprint: UInt64?,
        cpu: Double? = nil,
        startedAt: Date? = nil,
        path: String? = nil
    ) -> GroupMember {
        GroupMember(
            pid: pid,
            ppid: 1,
            uid: 501,
            name: name,
            path: path ?? "/tmp/\(name)",
            footprint: footprint,
            cpuPercent: cpu,
            startedAt: startedAt
        )
    }
}
