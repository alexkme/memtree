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
    case top(sort: TopSort)
    case tree(png: String, openAfterWrite: Bool, cpu: Bool)
    case history(bucket: HistoryBucket)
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
        var expectPNG = false

        for token in tokens {
            if expectPNG {
                png = token
                expectPNG = false
                continue
            }
            switch token {
            case "--json":
                json = true
            case "--help", "-h", "help":
                return CLIInvocation(json: json, command: .help)
            case "--mem":
                sort = .memory
            case "--cpu":
                sort = .cpu
            case "--open":
                openAfterWrite = true
            case "--png":
                expectPNG = true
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

        switch command {
        case nil, "help":
            return CLIInvocation(json: json, command: .help)
        case "status":
            return CLIInvocation(json: json, command: .status)
        case "top":
            return CLIInvocation(json: json, command: .top(sort: sort))
        case "tree":
            guard let png else { throw CLIParseError.missingPNGPath }
            return CLIInvocation(
                json: json,
                command: .tree(png: png, openAfterWrite: openAfterWrite, cpu: sort == .cpu)
            )
        case "history":
            guard let bucket else { throw CLIParseError.missingHistoryBucket }
            return CLIInvocation(json: json, command: .history(bucket: bucket))
        case let name?:
            throw CLIParseError.unknownCommand(name)
        }
    }
}

public enum CLIHelp {
    public static let text = """
    memtree — 메뉴바에 메모리 사용량을 보여주는 가벼운 도구

    사용법:
      memtree                       메뉴바 앱을 실행합니다
      memtree status                메모리, 압력, 스왑, CPU
      memtree top [--mem|--cpu]     앱 그룹 상위 목록
      memtree tree --png <파일> [--open] [--cpu]
      memtree history --1m|--5m     링 버퍼 요약
      memtree --json <명령>         JSON으로 출력
      memtree --help

    설치 링크: ~/.local/bin/memtree
    """
}

extension CLIParseError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .missingPNGPath:
            return "tree 명령에는 --png <파일>이 필요합니다."
        case .missingHistoryBucket:
            return "history 명령에는 --1m 또는 --5m이 필요합니다."
        case let .unknownCommand(name):
            return "알 수 없는 인자입니다: \(name)"
        }
    }
}
