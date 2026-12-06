import XCTest
@testable import MemtreeCore

private final class ExitCodeBox: @unchecked Sendable {
    var value: Int32 = -1
}

private final class ResponseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    private var fulfilled = false

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ chunk: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storage.append(chunk)
        if fulfilled { return false }
        fulfilled = true
        return true
    }
}

final class MCPTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_764_470_661)
    private let version = SupportVersion.short

    func testInitializeListAndCallRoundTrip() throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        var session = makeSession(directory: directory)
        let payload = try framed([
            "id": 1,
            "jsonrpc": "2.0",
            "method": "initialize",
            "params": [
                "clientInfo": ["name": "test", "version": "0"],
                "protocolVersion": "2024-11-05"
            ]
        ]) + framedObject([
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ]) + framed([
            "id": 2,
            "jsonrpc": "2.0",
            "method": "tools/list"
        ]) + framed([
            "id": 3,
            "jsonrpc": "2.0",
            "method": "tools/call",
            "params": ["arguments": [:], "name": "status"]
        ])
        let responses = try frames(session.consume(payload))
        XCTAssertEqual(responses.count, 3)

        let initialized = try XCTUnwrap(responses[0]["result"] as? [String: Any])
        XCTAssertEqual(initialized["protocolVersion"] as? String, "2024-11-05")
        let info = try XCTUnwrap(initialized["serverInfo"] as? [String: Any])
        XCTAssertEqual(info["name"] as? String, "memtree")
        XCTAssertEqual(info["version"] as? String, version)
        let capabilities = try XCTUnwrap(initialized["capabilities"] as? [String: Any])
        XCTAssertNotNil(capabilities["tools"])
        XCTAssertNil(capabilities["resources"])
        XCTAssertNil(capabilities["prompts"])

        let listed = try XCTUnwrap((responses[1]["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let names = listed.compactMap { $0["name"] as? String }
        XCTAssertEqual(names, ["status", "top", "group", "tree", "history", "find", "pressure", "diff", "leak", "spike"])
        XCTAssertFalse(names.contains("start"))
        XCTAssertFalse(names.contains("stop"))
        XCTAssertFalse(names.contains("open"))
        let leak = try XCTUnwrap(listed.first { $0["name"] as? String == "leak" })
        let leakText = try XCTUnwrap(leak["description"] as? String)
        XCTAssertTrue(leakText.contains("candidate"))
        XCTAssertTrue(leakText.contains("coverage"))
        for name in ["find", "diff", "spike"] {
            let text = try XCTUnwrap(listed.first { $0["name"] as? String == name }?["description"] as? String)
            XCTAssertTrue(text.contains("coverage"), name)
        }
        let historySchema = try XCTUnwrap(listed.first { $0["name"] as? String == "history" }?["inputSchema"] as? [String: Any])
        XCTAssertEqual(historySchema["required"] as? [String], ["bucket"])

        let call = try XCTUnwrap(responses[2]["result"] as? [String: Any])
        XCTAssertEqual(call["isError"] as? Bool, false)
        let envelope = try textObject(call)
        try assertSameEnvelope(envelope, cli(.status, directory: directory))
        XCTAssertEqual(responses[2]["id"] as? Int, 3)
    }

    func testNegotiatesUnknownProtocolAndEchoesKnownOne() throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        var session = makeSession(directory: directory)
        let unknown = try rpc(&session, method: "initialize", id: "a", params: ["protocolVersion": "1999-01-01"])
        XCTAssertEqual((unknown["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        let echoed = try rpc(&session, method: "initialize", id: "b", params: ["protocolVersion": "2025-03-26"])
        XCTAssertEqual((echoed["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual(echoed["id"] as? String, "b")
    }

    func testEveryToolMatchesTheCLIEnvelope() throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        try writeHistory(directory)
        var session = makeSession(directory: directory)
        let cases: [(String, [String: Any], CLICommand)] = [
            ("status", [:], .status),
            ("top", ["sort": "cpu", "count": 0, "include_members": true], .top(sort: .cpu, group: nil, count: 0, includeMembers: true)),
            ("group", ["name": "Cursor", "count": 1, "sort": "memory"], .top(sort: .memory, group: "Cursor", count: 1, includeMembers: false)),
            ("tree", ["selector": "Cursor", "depth": 1, "min_mem": "200", "sort": "pid"], .tree(selector: .name("Cursor"), depth: 1, minimumMemory: 200, sort: .pid)),
            ("history", ["bucket": "1m", "count": 0], .history(bucket: .oneMinute, count: 0, since: nil)),
            ("find", ["query": "Cursor", "count": 1, "sort": "cpu", "since": "30m"], .find(query: "Cursor", count: 1, sort: .cpu, since: since("30m"))),
            ("pressure", ["since": "1h"], .pressure(since: since("1h"))),
            ("diff", ["since": "2h", "count": 3, "sort": "cpu"], .diff(count: 3, sort: .cpu, since: since("2h"))),
            ("leak", ["since": "12h", "count": 2], .leak(count: 2, since: since("12h"))),
            ("spike", [:], .spike(count: nil, since: nil))
        ]
        for item in cases {
            let (envelope, isError) = try tool(&session, name: item.0, arguments: item.1)
            let expected = try cli(item.2, directory: directory)
            try assertSameEnvelope(envelope, expected)
            XCTAssertEqual(isError, (expected["ok"] as? Bool) != true, item.0)
            XCTAssertNotNil(envelope["generated_at"])
        }
        let missing = try tool(&session, name: "group", arguments: ["name": "Nope"])
        try assertSameEnvelope(missing.envelope, cli(.top(sort: .memory, group: "Nope", count: nil, includeMembers: false), directory: directory))
        XCTAssertEqual(missing.isError, true)
        XCTAssertEqual((missing.envelope["error"] as? [String: Any])?["code"] as? String, "not_found")
    }

    func testCountAndSinceCutLikeTheCLI() throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        try writeHistory(directory)
        var session = makeSession(directory: directory)

        let defaults = try tool(&session, name: "history", arguments: ["bucket": "1m"]).envelope
        try assertSameEnvelope(defaults, cli(.history(bucket: .oneMinute, count: nil, since: nil), directory: directory))
        XCTAssertEqual((defaults["data"] as? [String: Any])?["returnedCount"] as? Int, 60)
        XCTAssertEqual((defaults["data"] as? [String: Any])?["storedCount"] as? Int, 100)

        let all = try tool(&session, name: "history", arguments: ["bucket": "1m", "count": 0]).envelope
        try assertSameEnvelope(all, cli(.history(bucket: .oneMinute, count: 0, since: nil), directory: directory))
        XCTAssertEqual((all["data"] as? [String: Any])?["returnedCount"] as? Int, 100)

        let window = try tool(&session, name: "history", arguments: ["bucket": "1m", "since": "30m", "count": 60]).envelope
        try assertSameEnvelope(window, cli(.history(bucket: .oneMinute, count: 60, since: since("30m")), directory: directory))
        let returned = try XCTUnwrap((window["data"] as? [String: Any])?["returnedCount"] as? Int)
        XCTAssertLessThan(returned, 60)
        XCTAssertGreaterThan(returned, 0)

        let top = try tool(&session, name: "top", arguments: ["count": 1]).envelope
        try assertSameEnvelope(top, cli(.top(sort: .memory, group: nil, count: 1, includeMembers: false), directory: directory))
        let rows = try XCTUnwrap((top["data"] as? [String: Any])?["groups"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.last?["isOther"] as? Bool, true)
        let whole = try tool(&session, name: "top", arguments: ["count": 0]).envelope
        let allRows = try XCTUnwrap((whole["data"] as? [String: Any])?["groups"] as? [[String: Any]])
        XCTAssertEqual(allRows.count, 3)
        XCTAssertFalse(allRows.contains { ($0["isOther"] as? Bool) == true })
    }

    func testUnavailableMalformedInputAndFraming() throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        var session = makeSession(directory: directory)
        let unavailable = try tool(&session, name: "start", arguments: [:])
        XCTAssertEqual(unavailable.isError, true)
        XCTAssertEqual(unavailable.envelope["ok"] as? Bool, false)
        XCTAssertEqual((unavailable.envelope["error"] as? [String: Any])?["code"] as? String, "unavailable")
        XCTAssertEqual(unavailable.envelope["command"] as? String, "start")

        let usage = try tool(&session, name: "history", arguments: [:])
        XCTAssertEqual(usage.isError, true)
        XCTAssertEqual((usage.envelope["error"] as? [String: Any])?["code"] as? String, "usage")

        let bad = try frames(session.consume(Data("Content-Length: 4\r\n\r\nnope".utf8)))
        XCTAssertEqual((bad.first?["error"] as? [String: Any])?["code"] as? Int, -32700)

        let unknown = try rpc(&session, method: "resources/list", id: 9, params: [:])
        XCTAssertEqual((unknown["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertNil(unknown["result"])

        let pingLine = Data(#"{"id":4,"jsonrpc":"2.0","method":"ping"}"#.utf8) + Data([0x0a])
        let ping = try frames(session.consume(pingLine))
        XCTAssertEqual((ping.first?["result"] as? [String: Any])?.isEmpty, true)
        XCTAssertEqual(ping.first?["id"] as? Int, 4)

        let note = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8) + Data([0x0a])
        let followed = note + Data(#"{"id":5,"jsonrpc":"2.0","method":"ping"}"#.utf8) + Data([0x0a])
        let quiet = try frames(session.consume(followed))
        XCTAssertEqual(quiet.count, 1)
        XCTAssertEqual(quiet.first?["id"] as? Int, 5)

        let message = try framed(["id": 6, "jsonrpc": "2.0", "method": "ping"])
        XCTAssertTrue(try frames(session.consume(Data(message.prefix(8)))).isEmpty)
        let rest = try frames(session.consume(Data(message.dropFirst(8))))
        XCTAssertEqual(rest.first?["id"] as? Int, 6)

        let header = Data("Content-Type: application/json\r\n\r\n{}".utf8)
        let missingLength = try frames(session.consume(header))
        XCTAssertEqual((missingLength.first?["error"] as? [String: Any])?["code"] as? Int, -32700)
    }

    func testStdioReturnsAShortFrameWithoutWaitingForEof() throws {
        let input = Pipe()
        let output = Pipe()
        let finished = DispatchSemaphore(value: 0)
        let exitCode = ExitCodeBox()
        let state = ResponseBox()
        let ready = expectation(description: "short frame response")
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { return }
            if state.append(chunk) {
                ready.fulfill()
            }
        }
        let clock = now
        let toolVersion = version
        Thread.detachNewThread {
            exitCode.value = MCPServer.run(
                input: input.fileHandleForReading,
                output: output.fileHandleForWriting,
                environment: MCPEnvironment(now: clock, toolVersion: toolVersion)
            )
            finished.signal()
        }

        try input.fileHandleForWriting.write(contentsOf: framedObject([
            "id": 1,
            "jsonrpc": "2.0",
            "method": "ping"
        ]))

        let result = XCTWaiter.wait(for: [ready], timeout: 2)
        output.fileHandleForReading.readabilityHandler = nil
        try input.fileHandleForWriting.close()
        XCTAssertEqual(finished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(exitCode.value, 0)
        let responses = try frames(state.data)
        XCTAssertEqual(responses.first?["id"] as? Int, 1)
    }

    func testMCPStaysOnTheCLIPath() throws {
        XCTAssertFalse(CLIParser.isGUILaunch(["memtree", "mcp"]))
        let invocation = try CLIParser.parse(["memtree", "mcp"])
        XCTAssertEqual(invocation.command, .mcp)
        XCTAssertTrue(CLIHelp.text.contains("memtree mcp"))
        XCTAssertTrue(CLIHelp.text.contains("Does not start the menu bar app"))
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "mcp", "extra"]))
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("memtree-mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func remove(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSession(directory: URL) -> MCPSession {
        MCPSession(environment: MCPEnvironment(
            now: now,
            toolVersion: version,
            historyDirectory: directory,
            processSnapshot: processes,
            hostSnapshot: host
        ))
    }

    private func writeHistory(_ directory: URL) throws {
        let store = HistoryStore(directory: directory)
        let start = now.addingTimeInterval(-100 * 60)
        for index in 0..<100 {
            store.record(HistorySample(
                timestamp: start.addingTimeInterval(Double(index) * 60),
                usedBytes: UInt64(index),
                totalBytes: 100,
                swapUsed: 1,
                swapTotal: 4,
                cpuPercent: 1.5,
                pressure: .normal
            ))
        }
    }

    private func since(_ token: String) -> Date {
        CLIParser.parseSince(token, now: now)!
    }

    private func cli(_ command: CLICommand, directory: URL) throws -> [String: Any] {
        let result = CLIRunner.execute(
            CLIInvocation(json: true, command: command),
            historyDirectory: directory,
            version: version,
            now: now,
            processSnapshot: processes,
            hostSnapshot: host
        )
        return try object(result.stdout)
    }

    private func tool(_ session: inout MCPSession, name: String, arguments: [String: Any]) throws -> (envelope: [String: Any], isError: Bool) {
        let response = try rpc(&session, method: "tools/call", id: 1, params: ["arguments": arguments, "name": name])
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let isError = try XCTUnwrap(result["isError"] as? Bool)
        return (try textObject(result), isError)
    }

    private func rpc(_ session: inout MCPSession, method: String, id: Any, params: [String: Any]?) throws -> [String: Any] {
        var message: [String: Any] = ["id": id, "jsonrpc": "2.0", "method": method]
        if let params { message["params"] = params }
        let responses = try frames(session.consume(framed(message)))
        return try XCTUnwrap(responses.first)
    }

    private func textObject(_ result: [String: Any]) throws -> [String: Any] {
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        return try object(text)
    }

    private func assertSameEnvelope(_ actual: [String: Any], _ expected: [String: Any]) throws {
        XCTAssertNotNil(actual["generated_at"] as? String)
        XCTAssertNotNil(expected["generated_at"] as? String)
        var left = actual
        var right = expected
        left.removeValue(forKey: "generated_at")
        right.removeValue(forKey: "generated_at")
        XCTAssertEqual(try canonical(left), try canonical(right))
    }

    private func object(_ text: String) throws -> [String: Any] {
        let data = Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func canonical(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func framed(_ object: [String: Any]) throws -> Data {
        framedObject(object)
    }

    private func framedObject(_ object: [String: Any]) -> Data {
        let body = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        var data = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        return data
    }

    private func frames(_ data: Data) throws -> [[String: Any]] {
        var bytes = [UInt8](data)
        var objects: [[String: Any]] = []
        while !bytes.isEmpty {
            while let first = bytes.first, first == 0x20 || first == 0x09 || first == 0x0a || first == 0x0d {
                bytes.removeFirst()
            }
            if bytes.isEmpty { break }
            let header = Array("Content-Length:".utf8)
            guard bytes.starts(with: header) else {
                XCTFail("response is not framed")
                return objects
            }
            bytes.removeFirst(header.count)
            while bytes.first == 0x20 { bytes.removeFirst() }
            var length = 0
            var digits = 0
            while let digit = bytes.first, digit >= 48 && digit <= 57 {
                length = length * 10 + Int(digit - 48)
                bytes.removeFirst()
                digits += 1
            }
            XCTAssertGreaterThan(digits, 0)
            let separator = Array("\r\n\r\n".utf8)
            guard bytes.starts(with: separator) else {
                XCTFail("missing header break")
                return objects
            }
            bytes.removeFirst(separator.count)
            let body = Data(bytes.prefix(length))
            bytes.removeFirst(length)
            objects.append(try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any]))
        }
        return objects
    }

    private var host: HostSnapshot {
        HostSnapshot(
            capturedAt: now,
            appBytes: 10,
            wiredBytes: 2,
            compressedBytes: 3,
            usedBytes: 15,
            totalBytes: 100,
            percent: 15,
            pressure: .normal,
            swapUsedBytes: 1,
            swapTotalBytes: 4,
            cpuPercent: 1.5
        )
    }

    private var processes: ProcessSnapshot {
        let cursor = GroupMember(pid: 990001, uid: 501, name: "Cursor", path: "/tmp/Cursor", footprint: 300, cpuPercent: 1.0, startedAt: now)
        let helper = GroupMember(pid: 990002, uid: 501, name: "Cursor Helper", path: "/tmp/Helper", footprint: 100, cpuPercent: 0.2)
        let other = GroupMember(pid: 990003, uid: 501, name: "Notes", path: "/tmp/Notes", footprint: 50, cpuPercent: 0.1)
        let small = GroupMember(pid: 990004, uid: 501, name: "Mail", path: "/tmp/Mail", footprint: 10, cpuPercent: 0.0)
        let groups = [
            ProcessGroup(id: "app:cursor", name: "Cursor", category: .app, footprint: 400, cpuPercent: 1.2, childCount: 2, pids: [990001, 990002], unreadableCount: 0, members: [cursor, helper]),
            ProcessGroup(id: "app:notes", name: "Notes", category: .app, footprint: 50, cpuPercent: 0.1, childCount: 1, pids: [990003], unreadableCount: 0, members: [other]),
            ProcessGroup(id: "app:mail", name: "Mail", category: .app, footprint: 10, cpuPercent: 0.0, childCount: 1, pids: [990004], unreadableCount: 0, members: [small])
        ]
        return ProcessSnapshot(groups: groups, takenAt: now, baseline: ProcessCPUBaseline(takenAt: now, nanosByPID: [:]))
    }
}
