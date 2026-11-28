import AppKit
import Darwin
import Foundation

/// A value the origin section can show without throwing when the process is unreadable.
public enum OriginText: Equatable, Sendable {
    case value(String)
    case unavailable
    case orphan
    case none

    public var display: String {
        switch self {
        case .value(let text):
            return text
        case .unavailable:
            return "Unavailable"
        case .orphan:
            return "Orphan"
        case .none:
            return "—"
        }
    }

    /// The whole value, when there is one to copy.
    public var copyText: String? {
        if case .value(let text) = self, !text.isEmpty { return text }
        return nil
    }
}

public struct ProcessAncestor: Equatable, Sendable {
    public var pid: Int32
    public var name: String

    public init(pid: Int32, name: String) {
        self.pid = pid
        self.name = name
    }
}

/// Where a process came from: directory, parents up to launchd, the responsible
/// app, a launchd label, the terminal, and listening ports.
public struct ProcessOrigin: Equatable, Sendable {
    public var workingDirectory: OriginText
    public var parents: [ProcessAncestor]
    /// The walk stopped because a parent could not be read.
    public var parentsUnreadable: Bool
    public var responsiblePID: Int32?
    public var responsibleName: OriginText
    public var launchd: OriginText
    public var tty: OriginText
    public var listeningPorts: OriginText

    public init(
        workingDirectory: OriginText,
        parents: [ProcessAncestor],
        parentsUnreadable: Bool,
        responsiblePID: Int32?,
        responsibleName: OriginText,
        launchd: OriginText,
        tty: OriginText,
        listeningPorts: OriginText
    ) {
        self.workingDirectory = workingDirectory
        self.parents = parents
        self.parentsUnreadable = parentsUnreadable
        self.responsiblePID = responsiblePID
        self.responsibleName = responsibleName
        self.launchd = launchd
        self.tty = tty
        self.listeningPorts = listeningPorts
    }
}

public enum ProcessOriginLogic {
    public static let launchdPID: Int32 = 1
    public static let serviceNameKey = "XPC_SERVICE_NAME"

    public enum LabelRead: Equatable, Sendable {
        /// The environment was read and named a service.
        case value(String)
        /// The environment was read and had no service name.
        case none
        /// The environment could not be read.
        case unavailable
    }

    public static func isLaunchd(pid: Int32, name: String) -> Bool {
        pid == launchdPID || name == "launchd"
    }

    /// Parents from the immediate parent up to and including launchd.
    /// A parent that cannot be read ends the walk and sets `unreadable`.
    public static func parentChain(
        ppid: Int32,
        lookup: (Int32) -> (name: String, ppid: Int32)?
    ) -> (chain: [ProcessAncestor], unreadable: Bool) {
        var chain: [ProcessAncestor] = []
        var current = ppid
        var seen = Set<Int32>()
        while current > 0, seen.insert(current).inserted, chain.count < 32 {
            guard let info = lookup(current) else {
                return (chain, true)
            }
            let name = info.name.isEmpty ? "PID" : info.name
            chain.append(ProcessAncestor(pid: current, name: name))
            if isLaunchd(pid: current, name: name) { break }
            current = info.ppid
        }
        return (chain, false)
    }

    /// A launchd child shows its job label. No label means it was reparented, so it is an orphan.
    /// Any other parent is not a launchd job.
    public static func launchdField(parentIsLaunchd: Bool, label: LabelRead) -> OriginText {
        guard parentIsLaunchd else { return .none }
        switch label {
        case .value(let text):
            return text.isEmpty ? .orphan : .value(text)
        case .none:
            return .orphan
        case .unavailable:
            return .unavailable
        }
    }

    public static func labelRead(environment: [String: String]?) -> LabelRead {
        guard let environment else { return .unavailable }
        let name = environment[serviceNameKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? .none : .value(name)
    }

    public static func listeningPorts(from entries: [OpenFileEntry]?) -> OriginText {
        guard let entries else { return .unavailable }
        let ports = entries.compactMap { entry -> String? in
            guard entry.kind == .socket, entry.text.contains("(LISTEN)") else { return nil }
            if let range = entry.text.range(of: " (LISTEN)") {
                return String(entry.text[..<range.lowerBound])
            }
            return entry.text
        }
        if ports.isEmpty { return .none }
        return .value(ports.joined(separator: ", "))
    }

    public static func tty(hasControlTerminal: Bool, deviceName: String?) -> OriginText {
        guard hasControlTerminal else { return .none }
        guard let deviceName else { return .none }
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "??" else { return .none }
        return .value(name)
    }

    /// `Foo.app` or `Bar.xpc` inside a path, without the extension.
    public static func bundleName(_ path: String, extension marker: String) -> String? {
        let suffix = ".\(marker)"
        let parts = path.split(separator: "/")
        guard let component = parts.last(where: { $0.hasSuffix(suffix) }) else { return nil }
        let name = component.dropLast(suffix.count)
        return name.isEmpty ? nil : String(name)
    }
}

@_silgen_name("responsibility_get_pid_responsible_for_pid")
private func responsibilityGetPID(_ pid: Int32, _ responsible: UnsafeMutablePointer<Int32>) -> Int32

public enum ProcessOriginReader {
    /// Reads origin fields for one process. A value the caller cannot see becomes
    /// `.unavailable` and the rest of the read continues.
    public static func read(pid: Int32, files: [OpenFileEntry]?) -> ProcessOrigin {
        guard pid > 0 else {
            return unavailableOrigin(files: files)
        }
        var bsd = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let bsdOK = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) > 0
        let ppid = bsdOK ? Int32(bsd.pbi_ppid) : 0
        let walked = ProcessOriginLogic.parentChain(ppid: ppid, lookup: lookup)
        let parentIsLaunchd = walked.chain.first.map {
            ProcessOriginLogic.isLaunchd(pid: $0.pid, name: $0.name)
        } ?? false
        let label = parentIsLaunchd
            ? ProcessOriginLogic.labelRead(environment: ProcessArguments.environment(pid: pid))
            : ProcessOriginLogic.LabelRead.none
        let responsible = responsibleApp(pid: pid)
        return ProcessOrigin(
            workingDirectory: workingDirectory(pid: pid),
            parents: walked.chain,
            parentsUnreadable: !bsdOK || walked.unreadable,
            responsiblePID: responsible?.pid,
            responsibleName: responsible?.name ?? .unavailable,
            launchd: ProcessOriginLogic.launchdField(parentIsLaunchd: parentIsLaunchd, label: label),
            tty: bsdOK ? controlTTY(bsd) : .unavailable,
            listeningPorts: ProcessOriginLogic.listeningPorts(from: files)
        )
    }

    private static func unavailableOrigin(files: [OpenFileEntry]?) -> ProcessOrigin {
        ProcessOrigin(
            workingDirectory: .unavailable,
            parents: [],
            parentsUnreadable: true,
            responsiblePID: nil,
            responsibleName: .unavailable,
            launchd: .unavailable,
            tty: .unavailable,
            listeningPorts: ProcessOriginLogic.listeningPorts(from: files)
        )
    }

    private static func lookup(_ pid: Int32) -> (name: String, ppid: Int32)? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) > 0 else { return nil }
        var name = ProcessInspector.processName(pid)
        if name.isEmpty { name = text(bsd.pbi_comm) }
        if name.isEmpty { name = text(bsd.pbi_name) }
        return (name, Int32(bsd.pbi_ppid))
    }

    private static func workingDirectory(pid: Int32) -> OriginText {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) > 0 else { return .unavailable }
        let path = text(info.pvi_cdir.vip_path)
        return path.isEmpty ? .unavailable : .value(path)
    }

    private static func controlTTY(_ bsd: proc_bsdinfo) -> OriginText {
        let hasTTY = bsd.pbi_flags & UInt32(PROC_FLAG_CTTY) != 0
        guard hasTTY else { return .none }
        let name = devname(dev_t(bsd.e_tdev), mode_t(S_IFCHR)).map { String(cString: $0) }
        return ProcessOriginLogic.tty(hasControlTerminal: true, deviceName: name)
    }

    private static func responsibleApp(pid: Int32) -> (pid: Int32, name: OriginText)? {
        var responsible: Int32 = 0
        guard responsibilityGetPID(pid, &responsible) == 0, responsible > 0 else { return nil }
        let name = applicationName(pid: responsible)
        return (responsible, name.isEmpty ? .unavailable : .value(name))
    }

    private static func applicationName(pid: Int32) -> String {
        if let app = NSRunningApplication(processIdentifier: pid),
           let localized = app.localizedName, !localized.isEmpty {
            return localized
        }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        if length > 0 {
            let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if let app = ProcessOriginLogic.bundleName(path, extension: "app") { return app }
        }
        return ProcessInspector.processName(pid)
    }

    private static func text<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
