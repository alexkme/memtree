import Darwin
import Foundation

/// stdio MCP for `memtree mcp`. No SDK, no timer, and no path into the menu bar app.
/// Responses use `Content-Length` framing. A client may send that framing or one JSON
/// object per line. Tool text is the schema v1 CLI envelope from `CLIRunner`.
public enum MCPServer {
    public static func run(
        input: FileHandle = .standardInput,
        output: FileHandle = .standardOutput,
        environment: MCPEnvironment = MCPEnvironment()
    ) -> Int32 {
        var session = MCPSession(environment: environment)
        // FileHandle.read(upToCount:) waits until the buffer is full. A client that sends
        // one short frame and then waits for the reply would stall. POSIX read returns
        // the bytes already in the pipe.
        var storage = [UInt8](repeating: 0, count: 64 * 1024)
        let fd = input.fileDescriptor
        while !session.stopped {
            let count = storage.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return 1
            }
            if count == 0 {
                do {
                    let tail = session.finish()
                    if !tail.isEmpty {
                        try output.write(contentsOf: tail)
                    }
                    return 0
                } catch {
                    return 1
                }
            }
            let response = session.consume(Data(storage.prefix(count)))
            if response.isEmpty { continue }
            do {
                try output.write(contentsOf: response)
            } catch {
                return 1
            }
        }
        return 0
    }
}

public struct MCPEnvironment: Sendable {
    /// When set, every tool call uses this clock. Production leaves it nil and reads the clock per call.
    public var now: Date?
    public var toolVersion: String
    public var historyDirectory: URL?
    public var processSnapshot: ProcessSnapshot?
    public var hostSnapshot: HostSnapshot?

    public init(
        now: Date? = nil,
        toolVersion: String = AppVersion.current,
        historyDirectory: URL? = nil,
        processSnapshot: ProcessSnapshot? = nil,
        hostSnapshot: HostSnapshot? = nil
    ) {
        self.now = now
        self.toolVersion = toolVersion
        self.historyDirectory = historyDirectory
        self.processSnapshot = processSnapshot
        self.hostSnapshot = hostSnapshot
    }

    func clock() -> Date {
        now ?? Date()
    }
}

public struct MCPSession: Sendable {
    public var environment: MCPEnvironment
    fileprivate var stopped = false
    private var buffer = Data()

    public init(environment: MCPEnvironment = MCPEnvironment()) {
        self.environment = environment
    }

    /// Append client bytes and return newly framed responses.
    public mutating func consume(_ data: Data) -> Data {
        if stopped { return Data() }
        buffer.append(data)
        return drain(atEOF: false)
    }

    /// End of stdin. A partial frame becomes one parse error.
    public mutating func finish() -> Data {
        if stopped { return Data() }
        return drain(atEOF: true)
    }

    private mutating func drain(atEOF: Bool) -> Data {
        var output = Data()
        while !stopped {
            switch take(atEOF: atEOF) {
            case .needMore:
                return output
            case .malformed:
                output.append(MCPCodec.frame(MCPCodec.parseError()))
            case .message(let body):
                if let response = MCPDispatch.response(for: body, environment: environment) {
                    output.append(MCPCodec.frame(response))
                }
            }
        }
        return output
    }

    private enum Take {
        case needMore
        case message(Data)
        case malformed
    }

    private static let maxBody = 8_000_000
    private static let maxHeader = 65_536

    private mutating func take(atEOF: Bool) -> Take {
        // Data.removeFirst leaves startIndex above zero. Later ranges are absolute.
        if buffer.startIndex != 0 {
            buffer = Data(buffer)
        }
        stripBOM()
        skipWhitespace()
        if buffer.isEmpty { return .needMore }
        if buffer[buffer.startIndex] == UInt8(ascii: "{") {
            return takeLine(atEOF: atEOF)
        }
        return takeHeaders(atEOF: atEOF)
    }

    private mutating func takeLine(atEOF: Bool) -> Take {
        guard let newline = newlineIndex() else {
            if atEOF || buffer.count > Self.maxBody {
                buffer.removeAll()
                return .malformed
            }
            return .needMore
        }
        let line = buffer.prefix(newline)
        buffer.removeFirst(newline + 1)
        var body = Data(line)
        if body.last == UInt8(ascii: "\r") { body.removeLast() }
        if body.isEmpty { return take(atEOF: atEOF) }
        return .message(body)
    }

    private mutating func takeHeaders(atEOF: Bool) -> Take {
        guard let separator = headerSeparator() else {
            if atEOF || buffer.count > Self.maxHeader {
                buffer.removeAll()
                return .malformed
            }
            return .needMore
        }
        let headerBytes = buffer.prefix(separator.lowerBound)
        guard let headerText = String(data: headerBytes, encoding: .utf8),
              let length = contentLength(headerText),
              length >= 0 else {
            buffer.removeSubrange(0..<separator.upperBound)
            return .malformed
        }
        if length > Self.maxBody {
            buffer.removeAll()
            stopped = true
            return .malformed
        }
        let bodyStart = separator.upperBound
        let bodyEnd = bodyStart + length
        guard buffer.count >= bodyEnd else {
            if atEOF {
                buffer.removeAll()
                return .malformed
            }
            return .needMore
        }
        let body = buffer.subdata(in: bodyStart..<bodyEnd)
        buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        return .message(body)
    }

    private mutating func stripBOM() {
        let bom: [UInt8] = [0xef, 0xbb, 0xbf]
        if buffer.starts(with: bom) {
            let end = buffer.index(buffer.startIndex, offsetBy: bom.count)
            buffer.removeSubrange(buffer.startIndex..<end)
        }
    }

    private mutating func skipWhitespace() {
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let byte = buffer[index]
            if byte != 0x20 && byte != 0x09 && byte != 0x0a && byte != 0x0d { break }
            index = buffer.index(after: index)
        }
        if index > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex..<index)
        }
    }

    private func newlineIndex() -> Int? {
        var inString = false
        var escaped = false
        for (offset, byte) in buffer.enumerated() {
            if inString {
                if escaped {
                    escaped = false
                    continue
                }
                if byte == UInt8(ascii: "\\") {
                    escaped = true
                    continue
                }
                if byte == UInt8(ascii: "\"") { inString = false }
                continue
            }
            if byte == UInt8(ascii: "\"") {
                inString = true
                continue
            }
            if byte == 0x0a { return offset }
        }
        return nil
    }

    private func headerSeparator() -> Range<Data.Index>? {
        let crlf = Data([0x0d, 0x0a, 0x0d, 0x0a])
        let lf = Data([0x0a, 0x0a])
        let crlfRange = buffer.range(of: crlf)
        let lfRange = buffer.range(of: lf)
        switch (crlfRange, lfRange) {
        case let (left?, right?):
            return left.lowerBound <= right.lowerBound ? left : right
        case let (left?, nil):
            return left
        case let (nil, right?):
            return right
        case (nil, nil):
            return nil
        }
    }

    private func contentLength(_ headers: String) -> Int? {
        var found: Int?
        for raw in headers.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "content-length" {
                if found != nil { return nil }
                guard let parsed = Int(value), parsed >= 0, value.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                    return nil
                }
                found = parsed
            }
        }
        return found
    }
}

enum MCPCodec {
    static let supportedProtocols = ["2024-11-05", "2025-03-26", "2025-06-18"]
    static let latestProtocol = "2025-06-18"
    static let instructions = """
    Tool results are memtree schema v1 JSON envelopes in one text content item. \
    Read ok first. On find, diff, leak, and spike, read coverage before concluding. \
    leak is a candidate list, not a diagnosis. count 0 means all. \
    This process exits when stdin closes. It does not start the menu bar or tray app.
    """

    static func frame(_ json: String) -> Data {
        var data = Data("Content-Length: \(json.utf8.count)\r\n\r\n".utf8)
        data.append(contentsOf: json.utf8)
        return data
    }

    static func parseError() -> String {
        error(id: NSNull(), code: -32700, message: "Parse error")
    }

    static func error(id: Any, code: Int, message: String) -> String {
        encode([
            "error": ["code": code, "message": message],
            "id": id,
            "jsonrpc": "2.0"
        ])
    }

    static func result(id: Any, _ result: [String: Any]) -> String {
        encode(["id": id, "jsonrpc": "2.0", "result": result])
    }

    static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"error":{"code":-32603,"message":"Internal error"},"id":null,"jsonrpc":"2.0"}"#
        }
        return text
    }

    static func negotiate(_ params: [String: Any]) -> String {
        if let version = params["protocolVersion"] as? String, supportedProtocols.contains(version) {
            return version
        }
        return latestProtocol
    }
}

enum MCPDispatch {
    static func response(for body: Data, environment: MCPEnvironment) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) else {
            return MCPCodec.parseError()
        }
        guard let message = object as? [String: Any] else {
            return MCPCodec.error(id: NSNull(), code: -32600, message: "Invalid request")
        }
        let hasID = message.keys.contains("id")
        let id: Any = message["id"] ?? NSNull()
        guard message["jsonrpc"] as? String == "2.0" else {
            return hasID ? MCPCodec.error(id: id, code: -32600, message: "Invalid request") : MCPCodec.parseError()
        }
        guard let method = message["method"] as? String else {
            return hasID ? MCPCodec.error(id: id, code: -32600, message: "Invalid request") : nil
        }
        if !hasID {
            return nil
        }
        if let params = message["params"], !(params is [String: Any]), !(params is NSNull) {
            return MCPCodec.error(id: id, code: -32602, message: "Invalid params")
        }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return MCPCodec.result(id: id, initializeResult(params, environment: environment))
        case "ping":
            return MCPCodec.result(id: id, [:])
        case "tools/list":
            return MCPCodec.result(id: id, ["tools": MCPTools.definitions()])
        case "tools/call":
            return MCPCodec.result(id: id, call(params, environment: environment))
        default:
            return MCPCodec.error(id: id, code: -32601, message: "Method not found")
        }
    }

    private static func initializeResult(_ params: [String: Any], environment: MCPEnvironment) -> [String: Any] {
        [
            "capabilities": ["tools": ["listChanged": false]],
            "instructions": MCPCodec.instructions,
            "protocolVersion": MCPCodec.negotiate(params),
            "serverInfo": ["name": "memtree", "version": environment.toolVersion]
        ]
    }

    private static func call(_ params: [String: Any], environment: MCPEnvironment) -> [String: Any] {
        guard let name = params["name"] as? String, !name.isEmpty else {
            let text = failure("unknown", code: CLIJSON.usage, message: "tools/call requires a tool name.", environment: environment)
            return toolResult(text: text, isError: true)
        }
        let arguments: [String: Any]
        if params.keys.contains("arguments"), !(params["arguments"] is NSNull) {
            guard let object = params["arguments"] as? [String: Any] else {
                let text = failure(name, code: CLIJSON.usage, message: "Tool arguments must be an object.", environment: environment)
                return toolResult(text: text, isError: true)
            }
            arguments = object
        } else {
            arguments = [:]
        }
        let text: String
        switch MCPTools.bind(name: name, arguments: arguments, now: environment.clock()) {
        case .unavailable:
            text = failure(
                name,
                code: CLIJSON.unavailable,
                message: "\(name) is not available on this platform.",
                environment: environment
            )
        case .usage(let message):
            text = failure(name, code: CLIJSON.usage, message: message, environment: environment)
        case .invocation(let invocation):
            let result = CLIRunner.execute(
                invocation,
                historyDirectory: environment.historyDirectory,
                version: environment.toolVersion,
                now: environment.clock(),
                processSnapshot: environment.processSnapshot,
                hostSnapshot: environment.hostSnapshot
            )
            text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return toolResult(text: text, isError: !envelopeOK(text))
    }

    private static func failure(_ command: String, code: String, message: String, environment: MCPEnvironment) -> String {
        CLIJSON.failure(
            command: command,
            code: code,
            message: message,
            toolVersion: environment.toolVersion,
            now: environment.clock()
        )
    }

    private static func envelopeOK(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = object["ok"] as? Bool else {
            return false
        }
        return ok
    }

    private static func toolResult(text: String, isError: Bool) -> [String: Any] {
        [
            "content": [["text": text, "type": "text"]],
            "isError": isError
        ]
    }
}

enum MCPTools {
    private struct Spec {
        var name: String
        var description: String
        var schema: [String: Any]
    }

    static func definitions() -> [[String: Any]] {
        specs().map { spec in
            [
                "description": spec.description,
                "inputSchema": spec.schema,
                "name": spec.name
            ]
        }
    }

    static func bind(name: String, arguments: [String: Any], now: Date) -> Bound {
        guard specs().contains(where: { $0.name == name }) else { return .unavailable }
        do {
            let invocation = try invocation(name: name, arguments: arguments, now: now)
            return .invocation(invocation)
        } catch let error as ArgUsage {
            return .usage(error.message)
        } catch {
            return .usage("Invalid tool arguments.")
        }
    }

    enum Bound {
        case invocation(CLIInvocation)
        case usage(String)
        case unavailable
    }

    private static let envelopeNote = "The text content is the schema v1 CLI envelope."

    private static func specs() -> [Spec] {
        [
        Spec(
            name: "status",
            description: "Current host memory and CPU. On macOS this includes pressure and swap. Read ok before the numbers. \(envelopeNote)",
            schema: schema(properties: [:])
        ),
        Spec(
            name: "top",
            description: "Groups using the most memory or CPU. sort is memory (default) or cpu. count defaults to 20 and adds an Other row. count 0 lists every group and omits Other. include_members defaults to false. \(envelopeNote)",
            schema: schema(properties: [
                "count": countProperty("Default 20. 0 means every group and no Other row."),
                "include_members": ["description": "Default false.", "type": "boolean"],
                "sort": enumProperty(["memory", "cpu"], "Default memory.")
            ])
        ),
        Spec(
            name: "group",
            description: "Processes in one macOS app group. name is required. sort defaults to memory. Omit count, or pass 0, to list every member. macOS only. \(envelopeNote)",
            schema: schema(properties: [
                "count": countProperty("Omit or pass 0 to list every member."),
                "name": ["description": "Group name.", "type": "string"],
                "sort": enumProperty(["memory", "cpu"], "Default memory.")
            ], required: ["name"])
        ),
        Spec(
            name: "tree",
            description: "macOS process tree. selector is a display name or PID. depth limits levels. min_mem is a size such as 100M. sort is mem (default), cpu, or pid. macOS only. \(envelopeNote)",
            schema: schema(properties: [
                "depth": ["description": "Positive level limit.", "minimum": 1, "type": "integer"],
                "min_mem": ["description": "Size such as 100M.", "type": "string"],
                "selector": ["description": "Display name or PID. Omit for the whole tree.", "type": "string"],
                "sort": enumProperty(["mem", "cpu", "pid"], "Default mem.")
            ])
        ),
        Spec(
            name: "history",
            description: "Host memory samples. bucket is required: 1m or 5m. count defaults to 60 after since. count 0 is the whole window. since is an ISO 8601 time or a duration such as 1h. \(envelopeNote)",
            schema: schema(properties: [
                "bucket": enumProperty(["1m", "5m"], "Required."),
                "count": countProperty("Default 60. 0 means the whole window."),
                "since": sinceProperty("Applied before count. Omit for no time cutoff.")
            ], required: ["bucket"])
        ),
        Spec(
            name: "find",
            description: "Current matches for a name or PID, plus a group trend when the series has that id. query is required. count defaults to 20. sort defaults to memory. since defaults to 1h. Read coverage and trendAvailable before treating a short series as a trend. \(envelopeNote)",
            schema: schema(properties: [
                "count": countProperty("Default 20. 0 means every match."),
                "query": ["description": "Name or PID.", "type": "string"],
                "since": sinceProperty("Default 1h."),
                "sort": enumProperty(["memory", "cpu"], "Default memory.")
            ], required: ["query"])
        ),
        Spec(
            name: "pressure",
            description: "Unused memory and, on macOS, the pressure level. since is optional and adds peaks from host history. \(envelopeNote)",
            schema: schema(properties: [
                "since": sinceProperty("Omit for the current reading only.")
            ])
        ),
        Spec(
            name: "diff",
            description: "Change from the first group sample in the window to the last. since defaults to 1h. count defaults to 20. sort defaults to memory. A missing start is appeared, not a rise from zero. Read coverage before judging a short series. \(envelopeNote)",
            schema: schema(properties: [
                "count": countProperty("Default 20. 0 means every group in the window."),
                "since": sinceProperty("Default 1h."),
                "sort": enumProperty(["memory", "cpu"], "Default memory.")
            ])
        ),
        Spec(
            name: "leak",
            description: "Candidate groups whose memory rose steadily. This is a candidate list, not a diagnosis. since defaults to 24h. count defaults to 10. Read coverage before concluding a leak. A jump in one interval is left for spike. \(envelopeNote)",
            schema: schema(properties: [
                "count": countProperty("Default 10. 0 means every candidate."),
                "since": sinceProperty("Default 24h.")
            ])
        ),
        Spec(
            name: "spike",
            description: "Host memory or CPU jumps, and the groups that moved with them. since defaults to 24h. count defaults to 10. unexplainedBytes is the host jump the recorded groups do not explain. Read coverage before naming a cause. \(envelopeNote)",
            schema: schema(properties: [
                "count": countProperty("Default 10. 0 means every event."),
                "since": sinceProperty("Default 24h.")
            ])
        )
        ]
    }

    private static func invocation(name: String, arguments: [String: Any], now: Date) throws -> CLIInvocation {
        let command: CLICommand
        switch name {
        case "status":
            try rejectUnknown(arguments, allowed: [])
            command = .status
        case "top":
            try rejectUnknown(arguments, allowed: ["sort", "count", "include_members"])
            command = .top(
                sort: try sort(arguments, default: .memory),
                group: nil,
                count: try count(arguments),
                includeMembers: try flag(arguments, "include_members")
            )
        case "group":
            try rejectUnknown(arguments, allowed: ["name", "sort", "count"])
            command = .top(
                sort: try sort(arguments, default: .memory),
                group: try requiredText(arguments, "name", missing: "group requires name."),
                count: try count(arguments),
                includeMembers: false
            )
        case "tree":
            try rejectUnknown(arguments, allowed: ["selector", "depth", "min_mem", "sort"])
            command = .tree(
                selector: try selector(arguments),
                depth: try depth(arguments),
                minimumMemory: try minimumMemory(arguments),
                sort: try treeSort(arguments)
            )
        case "history":
            try rejectUnknown(arguments, allowed: ["bucket", "since", "count"])
            command = .history(bucket: try bucket(arguments), count: try count(arguments), since: try since(arguments, now: now))
        case "find":
            try rejectUnknown(arguments, allowed: ["query", "count", "sort", "since"])
            command = .find(
                query: try requiredText(arguments, "query", missing: "find requires query."),
                count: try count(arguments),
                sort: try sort(arguments, default: .memory),
                since: try since(arguments, now: now)
            )
        case "pressure":
            try rejectUnknown(arguments, allowed: ["since"])
            command = .pressure(since: try since(arguments, now: now))
        case "diff":
            try rejectUnknown(arguments, allowed: ["since", "count", "sort"])
            command = .diff(count: try count(arguments), sort: try sort(arguments, default: .memory), since: try since(arguments, now: now))
        case "leak":
            try rejectUnknown(arguments, allowed: ["since", "count"])
            command = .leak(count: try count(arguments), since: try since(arguments, now: now))
        case "spike":
            try rejectUnknown(arguments, allowed: ["since", "count"])
            command = .spike(count: try count(arguments), since: try since(arguments, now: now))
        default:
            throw ArgUsage("\(name) is not available on this platform.")
        }
        return CLIInvocation(json: true, command: command)
    }

    private static func schema(properties: [String: Any], required: [String] = []) -> [String: Any] {
        var object: [String: Any] = [
            "additionalProperties": false,
            "properties": properties,
            "type": "object"
        ]
        if !required.isEmpty {
            object["required"] = required
        }
        return object
    }

    private static func enumProperty(_ values: [String], _ description: String) -> [String: Any] {
        ["description": description, "enum": values, "type": "string"]
    }

    private static func countProperty(_ description: String) -> [String: Any] {
        ["description": description, "minimum": 0, "type": "integer"]
    }

    private static func sinceProperty(_ description: String) -> [String: Any] {
        ["description": description, "type": "string"]
    }

    private static func rejectUnknown(_ arguments: [String: Any], allowed: Set<String>) throws {
        let extra = arguments.keys.filter { !allowed.contains($0) }.sorted()
        if !extra.isEmpty {
            throw ArgUsage("Unknown tool argument: \(extra.joined(separator: ", ")).")
        }
    }

    private static func count(_ arguments: [String: Any]) throws -> Int? {
        guard arguments.keys.contains("count") else { return nil }
        guard let number = integer(arguments["count"]), number >= 0 else {
            throw ArgUsage("count must be a whole number of 0 or more.")
        }
        return number
    }

    private static func since(_ arguments: [String: Any], now: Date) throws -> Date? {
        guard arguments.keys.contains("since") else { return nil }
        guard let text = arguments["since"] as? String else {
            throw ArgUsage("since must be a string.")
        }
        guard let date = CLIParser.parseSince(text, now: now) else {
            throw ArgUsage("Invalid since: \(text). Use an ISO 8601 time, or a duration like 30m, 1h, or 7d.")
        }
        return date
    }

    private static func sort(_ arguments: [String: Any], default fallback: TopSort) throws -> TopSort {
        guard arguments.keys.contains("sort") else { return fallback }
        guard let text = arguments["sort"] as? String, let parsed = TopSort(rawValue: text) else {
            throw ArgUsage("sort must be \"memory\" or \"cpu\".")
        }
        return parsed
    }

    private static func treeSort(_ arguments: [String: Any]) throws -> ProcessTreeSort {
        guard arguments.keys.contains("sort") else { return .mem }
        guard let text = arguments["sort"] as? String, let parsed = ProcessTreeSort(rawValue: text) else {
            throw ArgUsage("sort must be \"mem\", \"cpu\", or \"pid\".")
        }
        return parsed
    }

    private static func flag(_ arguments: [String: Any], _ key: String) throws -> Bool {
        guard arguments.keys.contains(key) else { return false }
        guard let number = arguments[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw ArgUsage("\(key) must be a boolean.")
        }
        return number.boolValue
    }

    private static func requiredText(_ arguments: [String: Any], _ key: String, missing: String) throws -> String {
        guard arguments.keys.contains(key) else { throw ArgUsage(missing) }
        guard let text = arguments[key] as? String else {
            throw ArgUsage("\(key) must be a string.")
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ArgUsage(missing)
        }
        return text
    }

    private static func selector(_ arguments: [String: Any]) throws -> ProcessTreeSelector? {
        guard arguments.keys.contains("selector") else { return nil }
        guard let text = arguments["selector"] as? String else {
            throw ArgUsage("selector must be a string.")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw ArgUsage("selector must be a name or PID.")
        }
        if trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard let pid = Int32(trimmed) else { throw ArgUsage("Invalid PID: \(trimmed).") }
            return .pid(pid)
        }
        return .name(trimmed)
    }

    private static func depth(_ arguments: [String: Any]) throws -> Int? {
        guard arguments.keys.contains("depth") else { return nil }
        guard let number = integer(arguments["depth"]), number >= 1 else {
            throw ArgUsage("depth must be a positive whole number.")
        }
        return number
    }

    private static func minimumMemory(_ arguments: [String: Any]) throws -> UInt64? {
        guard arguments.keys.contains("min_mem") else { return nil }
        guard let text = arguments["min_mem"] as? String, let bytes = ByteFormat.parse(text) else {
            throw ArgUsage("min_mem must be a size such as 100M.")
        }
        return bytes
    }

    private static func bucket(_ arguments: [String: Any]) throws -> HistoryBucket {
        guard arguments.keys.contains("bucket") else {
            throw ArgUsage("history requires bucket \"1m\" or \"5m\".")
        }
        guard let text = arguments["bucket"] as? String else {
            throw ArgUsage("bucket must be a string.")
        }
        switch text {
        case "1m": return .oneMinute
        case "5m": return .fiveMinute
        default: throw ArgUsage("history requires bucket \"1m\" or \"5m\".")
        }
    }

    private static func integer(_ value: Any?) -> Int? {
        // JSON 0 and 1 bridge to Bool, so the boolean check has to use the CoreFoundation type.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.rounded() == double, double >= Double(Int.min), double <= Double(Int.max) else { return nil }
        return number.intValue
    }
}

private struct ArgUsage: Error {
    var message: String
    init(_ message: String) { self.message = message }
}
