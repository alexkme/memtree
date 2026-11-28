import Foundation

/// A `memtree://` link. An unknown path is the memory treemap, the default screen.
public enum AppLink: Equatable, Sendable {
    case treemap(cpu: Bool)
    /// nil opens the process list. A PID asks that row to be expanded and selected.
    case processList(pid: Int32?)

    public var url: URL {
        switch self {
        case .treemap(false):
            return URL(string: "memtree://treemap/mem")!
        case .treemap(true):
            return URL(string: "memtree://treemap/cpu")!
        case .processList(nil):
            return URL(string: "memtree://tree")!
        case .processList(let pid?):
            return URL(string: "memtree://tree/\(pid)")!
        }
    }

    public static func parse(_ url: URL) -> AppLink {
        guard url.scheme?.caseInsensitiveCompare("memtree") == .orderedSame else {
            return .treemap(cpu: false)
        }
        let host = (url.host ?? "").lowercased()
        let parts = url.path.split(separator: "/").map { String($0) }
        switch host {
        case "treemap":
            if parts.isEmpty || parts == ["mem"] { return .treemap(cpu: false) }
            if parts == ["cpu"] { return .treemap(cpu: true) }
            return .treemap(cpu: false)
        case "tree":
            if parts.isEmpty { return .processList(pid: nil) }
            if parts.count == 1, let pid = Int32(parts[0]), pid > 0, String(pid) == parts[0] {
                return .processList(pid: pid)
            }
            return .treemap(cpu: false)
        default:
            return .treemap(cpu: false)
        }
    }
}

/// `memtree://tree/<PID>` keeps the full process list. A known PID is selected.
/// An unknown PID still opens the full list, with nothing selected.
public struct ProcessListLinkTarget: Equatable, Sendable {
    public var selectPID: Int32?

    public init(selectPID: Int32?) {
        self.selectPID = selectPID
    }
}

public enum ProcessListLink {
    public static func target(pid: Int32?, knownPIDs: Set<Int32>) -> ProcessListLinkTarget {
        guard let pid, knownPIDs.contains(pid) else {
            return ProcessListLinkTarget(selectPID: nil)
        }
        return ProcessListLinkTarget(selectPID: pid)
    }
}

public struct AppLinkOpener: Sendable {
    public var open: @Sendable (URL) -> Bool

    public init(open: @escaping @Sendable (URL) -> Bool) {
        self.open = open
    }

    /// `open` launches Memtree.app when the URL scheme is registered and the app is not running.
    public static let live = AppLinkOpener { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [url.absoluteString]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
