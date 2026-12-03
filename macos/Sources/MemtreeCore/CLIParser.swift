import Foundation

public enum TopSort: String, Equatable, Sendable {
    case memory
    case cpu
}

public enum HistoryBucket: String, Equatable, Sendable {
    case oneMinute
    case fiveMinute
}

public enum CLICommand: Equatable, Sendable {
    case help
    case status
    case top(sort: TopSort, group: String?, count: Int?, includeMembers: Bool)
    case tree(selector: ProcessTreeSelector?, depth: Int?, minimumMemory: UInt64?, sort: ProcessTreeSort)
    case treeImage(png: String, openAfterWrite: Bool, cpu: Bool)
    case history(bucket: HistoryBucket, count: Int?, since: Date?)
    case version
    case updateCheck
    case start
    case stop
    case open(AppLink)
    case find(query: String, count: Int?, sort: TopSort, since: Date?)
    case pressure(since: Date?)
    case diff(count: Int?, sort: TopSort, since: Date?)
    case leak(count: Int?, since: Date?)
    case spike(count: Int?, since: Date?)
    /// stdio MCP. The executable serves it and does not start the menu bar app.
    case mcp

    public var jsonName: String {
        switch self {
        case .help: return "help"
        case .status: return "status"
        case .top(_, let group, _, _): return group == nil ? "top" : "group"
        case .tree, .treeImage: return "tree"
        case .history: return "history"
        case .version: return "version"
        case .updateCheck: return "update-check"
        case .start: return "start"
        case .stop: return "stop"
        case .open: return "open"
        case .find: return "find"
        case .pressure: return "pressure"
        case .diff: return "diff"
        case .leak: return "leak"
        case .spike: return "spike"
        case .mcp: return "mcp"
        }
    }
}

public struct CLIInvocation: Equatable, Sendable {
    public var json: Bool
    public var command: CLICommand

    public init(json: Bool, command: CLICommand) {
        self.json = json
        self.command = command
    }
}

public enum CLIParseError: Error, Equatable, Sendable {
    case missingPNGPath
    case missingHistoryBucket
    case missingGroupName
    case missingOptionValue(String)
    case invalidTreeDepth(String)
    case invalidTreeSort(String)
    case invalidSize(String)
    case invalidPID(String)
    case invalidCount(String)
    case invalidSince(String)
    case rejectedFlag(String)
    case optionNotAllowed(String)
    case missingFindQuery
    case treeImageExcludesFilters
    case openRequiresPNG
    case optionOnlyForTree(String)
    case missingOpenTarget
    case invalidOpenTarget(String)
    case unknownCommand(String)
}

public enum CLIParser {
    public static func isGUILaunch(_ arguments: [String]) -> Bool {
        arguments.count <= 1
    }

    /// Command name for a JSON error when parsing failed. `top --group` is `group`.
    public static func jsonCommandName(_ arguments: [String]) -> String {
        let tokens = arguments.dropFirst().filter { $0 != "--json" }
        let known = [
            "status", "top", "tree", "history", "version", "update-check",
            "start", "stop", "open", "find", "pressure", "diff", "leak", "spike", "help", "mcp"
        ]
        let command = tokens.first { known.contains($0) }
        if command == "top", tokens.contains("--group") { return "group" }
        return command ?? "unknown"
    }

    public static func parse(_ arguments: [String], now: Date = Date()) throws -> CLIInvocation {
        let tokens = Array(arguments.dropFirst())
        var json = false
        var command: String?
        var sort = TopSort.memory
        var png: String?
        var openAfterWrite = false
        var bucket: HistoryBucket?
        var groupName: String?
        var expectPNG = false
        var expectGroup = false
        var expectDepth = false
        var expectMinMem = false
        var expectSort = false
        var expectCount = false
        var expectSince = false
        var depth: Int?
        var minimumMemory: UInt64?
        var treeSort: ProcessTreeSort?
        var explicitTreeSort = false
        var processToken: String?
        var findQuery: String?
        var treeOnlyFlag: String?
        var openTarget: String?
        var openArgument: String?
        var count: Int?
        var since: Date?
        var includeMembers = false

        for token in tokens {
            if isRejectedFlag(token) {
                throw CLIParseError.rejectedFlag(token)
            }
            if expectPNG {
                png = token
                expectPNG = false
                continue
            }
            if expectGroup {
                groupName = token
                expectGroup = false
                continue
            }
            if expectDepth {
                if token.allSatisfy(isASCIIDigit), let value = Int(token), value >= 1 {
                    depth = value
                    expectDepth = false
                    continue
                }
                throw CLIParseError.invalidTreeDepth(token)
            }
            if expectMinMem {
                guard let bytes = ByteFormat.parse(token) else {
                    throw CLIParseError.invalidSize(token)
                }
                minimumMemory = bytes
                expectMinMem = false
                continue
            }
            if expectSort {
                guard let parsed = ProcessTreeSort(rawValue: token.lowercased()) else {
                    throw CLIParseError.invalidTreeSort(token)
                }
                treeSort = parsed
                expectSort = false
                continue
            }
            if expectCount {
                guard token.allSatisfy(isASCIIDigit), let value = Int(token), value >= 0 else {
                    throw CLIParseError.invalidCount(token)
                }
                count = value
                expectCount = false
                continue
            }
            if expectSince {
                guard let parsed = parseSince(token, now: now) else {
                    throw CLIParseError.invalidSince(token)
                }
                since = parsed
                expectSince = false
                continue
            }
            switch token {
            case "--json":
                json = true
            case "--help", "-h", "help":
                return CLIInvocation(json: json, command: .help)
            case "--version", "-V":
                return CLIInvocation(json: json, command: .version)
            case "--mem":
                sort = .memory
                treeSort = .mem
            case "--cpu":
                sort = .cpu
                treeSort = .cpu
            case "--open":
                openAfterWrite = true
            case "--png":
                expectPNG = true
            case "--group":
                expectGroup = true
            case "--depth":
                expectDepth = true
                if treeOnlyFlag == nil { treeOnlyFlag = "--depth" }
            case "--min-mem":
                expectMinMem = true
                if treeOnlyFlag == nil { treeOnlyFlag = "--min-mem" }
            case "--sort":
                expectSort = true
                explicitTreeSort = true
                if treeOnlyFlag == nil { treeOnlyFlag = "--sort" }
            case "--1m":
                bucket = .oneMinute
            case "--5m":
                bucket = .fiveMinute
            case "--count":
                expectCount = true
            case "--since":
                expectSince = true
            case "--include-members":
                includeMembers = true
            default:
                if token.hasPrefix("-") {
                    throw CLIParseError.unknownCommand(token)
                }
                if command == nil {
                    command = token
                } else if command == "tree", processToken == nil {
                    processToken = token
                } else if command == "find", findQuery == nil {
                    findQuery = token
                } else if command == "open", openTarget == nil {
                    openTarget = token
                } else if command == "open", openArgument == nil {
                    openArgument = token
                } else {
                    throw CLIParseError.unknownCommand(token)
                }
            }
        }
        if expectPNG { throw CLIParseError.missingPNGPath }
        if expectGroup { throw CLIParseError.missingGroupName }
        if expectDepth { throw CLIParseError.missingOptionValue("--depth") }
        if expectMinMem { throw CLIParseError.missingOptionValue("--min-mem") }
        if expectSort { throw CLIParseError.missingOptionValue("--sort") }
        if expectCount { throw CLIParseError.missingOptionValue("--count") }
        if expectSince { throw CLIParseError.missingOptionValue("--since") }
        if let treeOnlyFlag, command != "tree" {
            throw CLIParseError.optionOnlyForTree(treeOnlyFlag)
        }
        if count != nil, !allowsCount(command) {
            throw CLIParseError.optionNotAllowed("--count")
        }
        if since != nil, !allowsSince(command) {
            throw CLIParseError.optionNotAllowed("--since")
        }
        if includeMembers, command != "top" {
            throw CLIParseError.optionNotAllowed("--include-members")
        }
        if groupName != nil, command != "top" {
            throw CLIParseError.optionNotAllowed("--group")
        }

        switch command {
        case nil, "help":
            return CLIInvocation(json: json, command: .help)
        case "status":
            return CLIInvocation(json: json, command: .status)
        case "top":
            return CLIInvocation(
                json: json,
                command: .top(sort: sort, group: groupName, count: count, includeMembers: includeMembers)
            )
        case "tree":
            if openAfterWrite, png == nil {
                throw CLIParseError.openRequiresPNG
            }
            if let png {
                if processToken != nil || depth != nil || minimumMemory != nil || explicitTreeSort {
                    throw CLIParseError.treeImageExcludesFilters
                }
                return CLIInvocation(
                    json: json,
                    command: .treeImage(png: png, openAfterWrite: openAfterWrite, cpu: sort == .cpu)
                )
            }
            return CLIInvocation(
                json: json,
                command: .tree(
                    selector: try selector(from: processToken),
                    depth: depth,
                    minimumMemory: minimumMemory,
                    sort: treeSort ?? .mem
                )
            )
        case "history":
            guard let bucket else { throw CLIParseError.missingHistoryBucket }
            return CLIInvocation(json: json, command: .history(bucket: bucket, count: count, since: since))
        case "version":
            return CLIInvocation(json: json, command: .version)
        case "update-check":
            return CLIInvocation(json: json, command: .updateCheck)
        case "start":
            return CLIInvocation(json: json, command: .start)
        case "stop":
            return CLIInvocation(json: json, command: .stop)
        case "open":
            return CLIInvocation(json: json, command: .open(try openLink(target: openTarget, argument: openArgument)))
        case "find":
            guard let findQuery else { throw CLIParseError.missingFindQuery }
            if findQuery.allSatisfy(isASCIIDigit) {
                guard Int32(findQuery) != nil else { throw CLIParseError.invalidPID(findQuery) }
            }
            return CLIInvocation(
                json: json,
                command: .find(query: findQuery, count: count, sort: sort, since: since)
            )
        case "pressure":
            return CLIInvocation(json: json, command: .pressure(since: since))
        case "diff":
            return CLIInvocation(json: json, command: .diff(count: count, sort: sort, since: since))
        case "leak":
            return CLIInvocation(json: json, command: .leak(count: count, since: since))
        case "spike":
            return CLIInvocation(json: json, command: .spike(count: count, since: since))
        case "mcp":
            return CLIInvocation(json: json, command: .mcp)
        case let name?:
            throw CLIParseError.unknownCommand(name)
        }
    }

    private static func allowsCount(_ command: String?) -> Bool {
        command == "top" || command == "history" || command == "find"
            || command == "diff" || command == "leak" || command == "spike"
    }

    private static func allowsSince(_ command: String?) -> Bool {
        command == "history" || command == "find" || command == "pressure"
            || command == "diff" || command == "leak" || command == "spike"
    }

    private static func isRejectedFlag(_ token: String) -> Bool {
        if token == "--limit" || token == "--all" || token == "--top" { return true }
        if token.hasPrefix("--limit=") || token.hasPrefix("--all=") || token.hasPrefix("--top=") { return true }
        return false
    }

    /// ISO 8601, or a whole number plus `m`, `h`, or `d` counted back from `now`.
    static func parseSince(_ token: String, now: Date) -> Date? {
        if let seconds = durationSeconds(token) {
            return now.addingTimeInterval(-seconds)
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        if let date = formatter.date(from: token) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: token)
    }

    private static func durationSeconds(_ token: String) -> TimeInterval? {
        guard token.count >= 2, let unit = token.last else { return nil }
        let number = token.dropLast()
        guard number.allSatisfy(isASCIIDigit), let value = Int(number), value >= 0 else { return nil }
        let seconds: Int
        switch unit {
        case "m": seconds = value * 60
        case "h": seconds = value * 3_600
        case "d": seconds = value * 86_400
        default: return nil
        }
        return TimeInterval(seconds)
    }

    private static func openLink(target: String?, argument: String?) throws -> AppLink {
        switch target {
        case "treemap":
            switch argument?.lowercased() {
            case nil, "mem":
                return .treemap(cpu: false)
            case "cpu":
                return .treemap(cpu: true)
            case let other?:
                throw CLIParseError.invalidOpenTarget(other)
            }
        case "tree":
            guard let argument else { return .processList(pid: nil) }
            guard argument.allSatisfy(isASCIIDigit), let pid = Int32(argument), pid > 0 else {
                throw CLIParseError.invalidPID(argument)
            }
            return .processList(pid: pid)
        case nil:
            throw CLIParseError.missingOpenTarget
        case let other?:
            throw CLIParseError.invalidOpenTarget(other)
        }
    }

    private static func selector(from token: String?) throws -> ProcessTreeSelector? {
        guard let token else { return nil }
        if token.allSatisfy(isASCIIDigit) {
            guard let pid = Int32(token) else { throw CLIParseError.invalidPID(token) }
            return .pid(pid)
        }
        return .name(token)
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }
}

public enum CLIHelp {
    public static let text = """
    memtree — a small menu bar memory tool

    Usage:
      memtree                       Run the menu bar app (attached to this terminal)
      memtree start                 Start the menu bar app in the background (no-op if running)
      memtree stop                  Quit the menu bar app
      memtree status                Memory, pressure, swap, CPU
      memtree top [--mem|--cpu] [--count N] [--group <name>] [--include-members]
                                    Top app groups. Default --count is 20, plus an Other row.
                                    --count 0 lists every group and omits Other.
                                    --group lists that group's processes (all, unless --count is set).
                                    --include-members adds processes to JSON groups.
      memtree find <name|pid> [--count N] [--mem|--cpu] [--since <when>]
                                    Current matches for a name or PID. JSON adds a group trend.
                                    --since defaults to 1h. Samples are kept every 5 minutes.
      memtree pressure [--since <when>]
                                    Pressure, unused memory, and optional history peaks.
      memtree diff [--mem|--cpu] [--count N] [--since <when>]
                                    Change from the first group sample in the window to the last.
                                    Default --since is 1h and --count is 20. A missing start is
                                    appeared, not a rise from zero.
      memtree leak [--count N] [--since <when>]
                                    Groups whose memory rose steadily. Default --since is 24h
                                    and --count is 10. A candidate is not a diagnosis.
      memtree spike [--count N] [--since <when>]
                                    Host memory or CPU jumps, and the groups that rose with them.
                                    Default --since is 24h and --count is 10.
      memtree tree [pid|name] [--depth N] [--min-mem SIZE] [--sort mem|cpu|pid]
                                    Process tree. A number is a PID. Other text matches
                                    the display name or executable. Unreadable values are "-".
      memtree tree --png <file> [--open] [--cpu]
      memtree history --1m|--5m [--count N] [--since <when>]
                                    Ring buffer summary. Default --count is 60. --count 0 is the whole window.
                                    --since is applied first. It takes an ISO 8601 time or a duration (30m, 1h, 7d).
      memtree open treemap [mem|cpu]
                                    Open the treemap. mem is the default. Starts the app if it is not running.
      memtree open tree [PID]       Open the process list. A PID is expanded and selected.
      memtree --version             Print the version and build number
      memtree update-check          Ask GitHub for the latest release (exit 1 if newer, 3 on error)
      memtree --json <command>      Print one JSON object (schema_version 1)
      memtree mcp                   Speak MCP on stdio for agents. Does not start the menu bar app.
      memtree --help

    Exit codes:
      0  success. update-check is current, or no release is published yet.
         start is already running, and stop is already stopped, also exit 0.
      1  the command ran but missed or failed (nothing matched, could not read or open).
         update-check exits 1 when a newer release exists. That is not a failure: read data.status.
      2  usage or parse error
      3  update-check could not reach the server or parse the response

    Examples:
      memtree tree
      memtree tree 123
      memtree tree node --depth 2
      memtree tree --min-mem 50M --sort cpu
      memtree --json top
      memtree --json history --1m --since 1h

    Install link: ~/.local/bin/memtree
    """
}

extension CLIParseError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .missingPNGPath:
            return "tree requires --png <file>."
        case .missingHistoryBucket:
            return "history requires --1m or --5m."
        case .missingGroupName:
            return "top --group requires a group name."
        case let .missingOptionValue(flag):
            return "\(flag) requires a value."
        case .invalidTreeDepth:
            return "tree --depth requires a positive whole number."
        case .invalidTreeSort:
            return "tree --sort requires mem, cpu, or pid."
        case let .invalidSize(token):
            return "Invalid size: \(token). Example: 50M."
        case let .invalidPID(token):
            return "Invalid PID: \(token)."
        case let .invalidCount(token):
            return "Invalid --count: \(token). Use a whole number of 0 or more."
        case let .invalidSince(token):
            return "Invalid --since: \(token). Use an ISO 8601 time, or a duration like 30m, 1h, or 7d."
        case let .rejectedFlag(flag):
            let name = flag.split(separator: "=").first.map(String.init) ?? flag
            switch name {
            case "--all":
                return "\(flag) is not a memtree option. Use --count 0 to show everything."
            case "--limit":
                return "\(flag) is not a memtree option. Use --count N. 0 means all."
            default:
                return "\(flag) is not a memtree option. Use top --count N."
            }
        case let .optionNotAllowed(flag):
            return "\(flag) is not valid for this command."
        case .missingFindQuery:
            return "find requires a name or PID."
        case .treeImageExcludesFilters:
            return "tree --png doesn't take a process, --depth, --min-mem, or --sort."
        case .openRequiresPNG:
            return "tree --open requires --png <file>."
        case let .optionOnlyForTree(flag):
            return "\(flag) is only valid for memtree tree."
        case .missingOpenTarget:
            return "open requires treemap or tree."
        case let .invalidOpenTarget(name):
            return "open doesn't understand \(name). Use treemap [mem|cpu] or tree [PID]."
        case let .unknownCommand(name):
            return "Unknown argument: \(name)"
        }
    }
}
