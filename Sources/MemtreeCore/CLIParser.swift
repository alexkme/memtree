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
    case tree(png: String, openAfterWrite: Bool, cpu: Bool)
    case history(bucket: HistoryBucket)
    case version
    case updateCheck
    case start
    case stop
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
            switch token {
            case "--json":
                json = true
            case "--help", "-h", "help":
                return CLIInvocation(json: json, command: .help)
            case "--version", "-V":
                return CLIInvocation(json: json, command: .version)
            case "--mem":
                sort = .memory
            case "--cpu":
                sort = .cpu
            case "--open":
                openAfterWrite = true
            case "--png":
                expectPNG = true
            case "--group":
                expectGroup = true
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

        switch command {
        case nil, "help":
            return CLIInvocation(json: json, command: .help)
        case "status":
            return CLIInvocation(json: json, command: .status)
        case "top":
            return CLIInvocation(json: json, command: .top(sort: sort, group: groupName))
        case "tree":
            guard let png else { throw CLIParseError.missingPNGPath }
            return CLIInvocation(
                json: json,
                command: .tree(png: png, openAfterWrite: openAfterWrite, cpu: sort == .cpu)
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
        case let name?:
            throw CLIParseError.unknownCommand(name)
        }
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
      memtree tree --png <file> [--open] [--cpu]
      memtree history --1m|--5m     Ring buffer summary
      memtree --version             Print the version and build number
      memtree update-check          Ask GitHub for the latest release (exit 1 if newer, 3 on error)
      memtree --json <command>      Print JSON
      memtree --help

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
        case let .unknownCommand(name):
            return "Unknown argument: \(name)"
        }
    }
}
