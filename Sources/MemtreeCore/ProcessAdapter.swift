import Foundation

/// 어댑터가 표시 이름을 만들 때 보는 정보. 실행 파일, argv, 부모만 쓰고 창 제목은 추측하지 않는다.
public struct ProcessAdapterInput: Equatable, Sendable {
    public var executablePath: String
    public var argv: [String]
    public var ppid: Int32
    public var parentPath: String?
    public var parentName: String?

    public init(
        executablePath: String,
        argv: [String],
        ppid: Int32,
        parentPath: String?,
        parentName: String?
    ) {
        self.executablePath = executablePath
        self.argv = argv
        self.ppid = ppid
        self.parentPath = parentPath
        self.parentName = parentName
    }
}

public struct ProcessPresentation: Equatable, Sendable {
    public var displayName: String
    /// 원래 실행 파일 이름. 표시 이름과 같으면 비운다.
    public var subtitle: String?

    public init(displayName: String, subtitle: String?) {
        self.displayName = displayName
        self.subtitle = subtitle
    }
}

/// 실행 파일과 argv로 표시 이름을 만든다. 맞지 않으면 nil.
public protocol ProcessAdapter: Sendable {
    func mightMatch(executablePath: String) -> Bool
    func presentation(for input: ProcessAdapterInput) -> ProcessPresentation?
}

/// 내장 어댑터를 순서대로 적용한다. 외부 JSON 팩은 아직 읽지 않고, 나중에 이 목록에 붙인다.
public struct ProcessAdapterRegistry: Sendable {
    private let adapters: [any ProcessAdapter]

    public init(adapters: [any ProcessAdapter]) {
        self.adapters = adapters
    }

    public static let builtIn = ProcessAdapterRegistry(adapters: [
        NodeProcessAdapter(),
        PythonProcessAdapter()
    ])

    public func mightMatch(executablePath: String) -> Bool {
        adapters.contains { $0.mightMatch(executablePath: executablePath) }
    }

    public func presentation(for input: ProcessAdapterInput) -> ProcessPresentation? {
        for adapter in adapters {
            if let presentation = adapter.presentation(for: input) {
                return presentation
            }
        }
        return nil
    }
}

public struct NodeProcessAdapter: ProcessAdapter {
    public init() {}

    public func mightMatch(executablePath: String) -> Bool {
        let base = ExecutableBasename.of(executablePath).lowercased()
        return base == "node" || base == "deno" || base == "bun"
    }

    public func presentation(for input: ProcessAdapterInput) -> ProcessPresentation? {
        guard mightMatch(executablePath: input.executablePath) else { return nil }
        if let title = ProcessCommandTitle.rewritten(argv0: input.argv.first ?? "", executablePath: input.executablePath) {
            if let argv = ProcessCommandTitle.commandArguments(title: title, executablePath: input.executablePath),
               let script = firstScript(argv) {
                let name = scriptLabel(script)
                if !name.isEmpty { return present(name, executablePath: input.executablePath) }
            }
            return present(title, executablePath: input.executablePath)
        }
        guard let script = firstScript(input.argv) else { return nil }
        let name = scriptLabel(script)
        guard !name.isEmpty else { return nil }
        return present(name, executablePath: input.executablePath)
    }

    private func present(_ name: String, executablePath: String) -> ProcessPresentation {
        ProcessPresentation(
            displayName: name,
            subtitle: ProcessCommandTitle.subtitle(executablePath: executablePath, displayName: name)
        )
    }

    private static let flagsWithValue: Set<String> = [
        "-r", "--require", "--import", "-e", "--eval", "-p", "--print",
        "--loader", "--experimental-loader", "--env-file", "--watch-path",
        "--test-reporter", "--test-reporter-destination", "-C", "--conditions"
    ]
    private static let scriptExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "tsx", "mts", "cts", "jsx"]
    private static let genericFiles: Set<String> = ["main", "index", "app", "server", "cli", "mod", "start"]
    private static let genericDirectories: Set<String> = [
        "src", "dist", "build", "lib", "bin", "app", "apps", "api", "scripts", "script",
        "cmd", "public", "out", "target", "test", "tests", "__tests__", "node_modules", ".bin"
    ]
    private static let stopDirectories: Set<String> = [
        "users", "home", "projects", "private", "volumes", "applications",
        "usr", "opt", "var", "tmp", "library"
    ]

    private func firstScript(_ argv: [String]) -> String? {
        var index = 1
        while index < argv.count {
            let arg = argv[index]
            if arg == "--" {
                index += 1
                break
            }
            if arg.hasPrefix("-") {
                index += Self.flagsWithValue.contains(arg) ? 2 : 1
                continue
            }
            let ext = URL(fileURLWithPath: arg).pathExtension.lowercased()
            if arg.contains("/") || Self.scriptExtensions.contains(ext) {
                return arg
            }
            index += 1
        }
        guard index < argv.count else { return nil }
        let arg = argv[index]
        guard !arg.hasPrefix("-") else { return nil }
        return arg
    }

    /// `node_modules/.bin/X`는 X. 흔한 진입 파일은 구조 폴더를 건너뛴 프로젝트 이름.
    private func scriptLabel(_ script: String) -> String {
        let parts = script.split(separator: "/").map(String.init)
        if let bin = parts.indices.last(where: { parts[$0] == ".bin" }),
           bin > 0, parts[bin - 1] == "node_modules", bin + 1 < parts.count, !parts[bin + 1].isEmpty {
            return parts[bin + 1]
        }
        let url = URL(fileURLWithPath: script)
        let file = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let stem = ext.isEmpty ? file : url.deletingPathExtension().lastPathComponent
        if Self.scriptExtensions.contains(ext), !Self.genericFiles.contains(stem.lowercased()) {
            return stem
        }
        var directories = url.pathComponents.filter { $0 != "/" }
        if !directories.isEmpty { directories.removeLast() }
        while let dir = directories.last {
            let lower = dir.lowercased()
            if Self.stopDirectories.contains(lower) { break }
            if !Self.genericDirectories.contains(lower) { return dir }
            directories.removeLast()
        }
        return stem.isEmpty ? file : stem
    }
}

public struct PythonProcessAdapter: ProcessAdapter {
    public init() {}

    public func mightMatch(executablePath: String) -> Bool {
        let base = ExecutableBasename.of(executablePath).lowercased()
        if base == "python" || base == "python3" { return true }
        let prefix = "python3."
        guard base.hasPrefix(prefix) else { return false }
        let rest = base.dropFirst(prefix.count)
        return !rest.isEmpty && rest.allSatisfy(\.isNumber)
    }

    public func presentation(for input: ProcessAdapterInput) -> ProcessPresentation? {
        guard mightMatch(executablePath: input.executablePath) else { return nil }
        if let title = ProcessCommandTitle.rewritten(argv0: input.argv.first ?? "", executablePath: input.executablePath) {
            if let argv = ProcessCommandTitle.commandArguments(title: title, executablePath: input.executablePath),
               let target = pythonTarget(argv), !target.isEmpty {
                return ProcessPresentation(
                    displayName: target,
                    subtitle: ProcessCommandTitle.subtitle(executablePath: input.executablePath, displayName: target)
                )
            }
            return ProcessPresentation(
                displayName: title,
                subtitle: ProcessCommandTitle.subtitle(executablePath: input.executablePath, displayName: title)
            )
        }
        guard let target = pythonTarget(input.argv), !target.isEmpty else { return nil }
        return ProcessPresentation(
            displayName: target,
            subtitle: ProcessCommandTitle.subtitle(executablePath: input.executablePath, displayName: target)
        )
    }

    /// `-m` 다음 모듈, 또는 스크립트 파일명. 값 없는 `-c`는 이름이 없다.
    private func pythonTarget(_ argv: [String]) -> String? {
        let args = Array(argv.dropFirst())
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--" {
                index += 1
                break
            }
            if arg == "-m" {
                guard index + 1 < args.count else { return nil }
                return args[index + 1]
            }
            if arg == "-c" || (arg.hasPrefix("-c") && arg != "-c") { return nil }
            if arg.hasPrefix("-") {
                index += (arg == "-W" || arg == "-X") ? 2 : 1
                continue
            }
            return URL(fileURLWithPath: arg).lastPathComponent
        }
        guard index < args.count else { return nil }
        return URL(fileURLWithPath: args[index]).lastPathComponent
    }
}

enum ExecutableBasename {
    static func of(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        let name = path[path.index(after: slash)...]
        return name.isEmpty ? path : String(name)
    }
}

enum ProcessCommandTitle {
    /// `node /path/main.js`처럼 실행 파일로 시작하는 제목은 argv로 다시 나눈다.
    /// 실행 파일로 시작하지 않으면 nil이고, 호출한 쪽이 제목을 그대로 쓴다.
    static func commandArguments(title: String, executablePath: String) -> [String]? {
        let tokens = split(title)
        guard let first = tokens.first, tokens.count >= 2 else { return nil }
        let base = ExecutableBasename.of(executablePath)
        let matchesPath = first == executablePath
        let matchesBase = first.caseInsensitiveCompare(base) == .orderedSame
        guard matchesPath || matchesBase else { return nil }
        return tokens
    }

    static func split(_ line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        for character in line {
            if let active = quote, character == active {
                quote = nil
                continue
            }
            if quote == nil, character == "\"" || character == "'" {
                quote = character
                continue
            }
            if quote == nil, character.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// argv[0]가 실행 파일이 아니면 process.title이 써 넣은 제목이다.
    static func rewritten(argv0: String, executablePath: String) -> String? {
        guard !argv0.isEmpty else { return nil }
        let base = ExecutableBasename.of(executablePath)
        if argv0 == executablePath || argv0 == base { return nil }
        if !argv0.contains(where: \.isWhitespace), ExecutableBasename.of(argv0) == base { return nil }
        if argv0.contains(where: \.isWhitespace),
           (argv0.hasPrefix("/") || argv0.hasPrefix("./") || argv0.hasPrefix("../")),
           ExecutableBasename.of(argv0) == base {
            return nil
        }
        return argv0
    }

    static func subtitle(executablePath: String, displayName: String) -> String? {
        let base = ExecutableBasename.of(executablePath)
        guard !base.isEmpty else { return nil }
        if base.caseInsensitiveCompare(displayName) == .orderedSame { return nil }
        return base
    }
}
