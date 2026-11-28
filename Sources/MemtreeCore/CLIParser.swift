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
    case top(sort: TopSort, group: String?)
    case tree(selector: ProcessTreeSelector?, depth: Int?, minimumMemory: UInt64?, sort: ProcessTreeSort)
    case treeImage(png: String, openAfterWrite: Bool, cpu: Bool)
    case history(bucket: HistoryBucket)
    case version
    case updateCheck
    case start
    case stop
    case open(AppLink)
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

    public static func parse(_ arguments: [String]) throws -> CLIInvocation {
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
        var depth: Int?
        var minimumMemory: UInt64?
        var treeSort: ProcessTreeSort?
        var explicitTreeSort = false
        var processToken: String?
        var treeOnlyFlag: String?
        var openTarget: String?
        var openArgument: String?

        for token in tokens {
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
            default:
                if token.hasPrefix("-") {
                    throw CLIParseError.unknownCommand(token)
                }
                if command == nil {
                    command = token
                } else if command == "tree", processToken == nil {
                    processToken = token
                } else if command == "open", openTarget == nil {
                    openTarget = token
                } else if command == "open", openArgument == nil {
                    openArgument = token
                } else {
                    throw CLIParseError.unknownCommand(token)
                }
            }
        }
        if expectPNG {
            throw CLIParseError.missingPNGPath
        }
        if expectGroup {
            throw CLIParseError.missingGroupName
        }
        if expectDepth {
            throw CLIParseError.missingOptionValue("--depth")
        }
        if expectMinMem {
            throw CLIParseError.missingOptionValue("--min-mem")
        }
        if expectSort {
            throw CLIParseError.missingOptionValue("--sort")
        }
        if let treeOnlyFlag, command != "tree" {
            throw CLIParseError.optionOnlyForTree(treeOnlyFlag)
        }

        switch command {
        case nil, "help":
            return CLIInvocation(json: json, command: .help)
        case "status":
            return CLIInvocation(json: json, command: .status)
        case "top":
            return CLIInvocation(json: json, command: .top(sort: sort, group: groupName))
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
            return CLIInvocation(json: json, command: .history(bucket: bucket))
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
        case let name?:
            throw CLIParseError.unknownCommand(name)
        }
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
      memtree top [--mem|--cpu] [--group <name>]
                                    Top app groups. --group lists that group's processes
      memtree tree [pid|name] [--depth N] [--min-mem SIZE] [--sort mem|cpu|pid]
                                    Process tree. A number is a PID. Other text matches
                                    the display name or executable. Unreadable values are "-".
      memtree tree --png <file> [--open] [--cpu]
      memtree history --1m|--5m     Ring buffer summary
      memtree open treemap [mem|cpu]
                                    Open the treemap. mem is the default. Starts the app if it is not running.
      memtree open tree [PID]       Open the process list. A PID is expanded and selected.
      memtree --version             Print the version and build number
      memtree update-check          Ask GitHub for the latest release (exit 1 if newer, 3 on error)
      memtree --json <command>      Print JSON
      memtree --help

    Examples:
      memtree tree
      memtree tree 123
      memtree tree node --depth 2
      memtree tree --min-mem 50M --sort cpu
      memtree --json tree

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
