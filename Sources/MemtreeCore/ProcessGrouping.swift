import Foundation

public struct ProcessSample: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var name: String
    public var path: String
    public var footprint: UInt64?
    public var cpuNanos: UInt64?

    public init(
        pid: Int32,
        ppid: Int32,
        uid: UInt32,
        name: String,
        path: String,
        footprint: UInt64?,
        cpuNanos: UInt64? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.path = path
        self.footprint = footprint
        self.cpuNanos = cpuNanos
    }
}

public enum ProcessCategory: String, Codable, Equatable, Sendable {
    case app
    case browser
    case developer
    case vm
    case system
    case other
}

public struct ProcessGroup: Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: ProcessCategory
    public var footprint: UInt64
    public var cpuPercent: Double?
    public var childCount: Int
    public var pids: [Int32]
    public var unreadableCount: Int

    public init(
        id: String,
        name: String,
        category: ProcessCategory,
        footprint: UInt64,
        cpuPercent: Double?,
        childCount: Int,
        pids: [Int32],
        unreadableCount: Int
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.footprint = footprint
        self.cpuPercent = cpuPercent
        self.childCount = childCount
        self.pids = pids
        self.unreadableCount = unreadableCount
    }
}

public enum BundlePath {
    /// 가장 바깥 앱 묶음. `Foo.app`과 코드 서명 클론의 `Foo.app.bundle`을 같다.
    public static func outermostApp(_ path: String) -> String? {
        var prefix: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            prefix.append(part)
            if part.hasSuffix(".app") || part.hasSuffix(".app.bundle") {
                let joined = prefix.joined(separator: "/")
                return joined.isEmpty ? nil : joined
            }
        }
        return nil
    }

    public static func bundleFileName(_ path: String) -> String? {
        guard let app = outermostApp(path) else { return nil }
        var name = URL(fileURLWithPath: app).lastPathComponent
        if name.hasSuffix(".bundle") { name = String(name.dropLast(".bundle".count)) }
        return name
    }
}

public enum ProcessGrouping {
    public static func group(
        _ samples: [ProcessSample],
        cpuPercentByPID: [Int32: Double] = [:]
    ) -> [ProcessGroup] {
        let byPID = Dictionary(samples.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var buckets: [String: Accumulator] = [:]
        for sample in samples {
            let key = resolve(sample, byPID: byPID)
            var bucket = buckets[key.id] ?? Accumulator(key: key)
            if let footprint = sample.footprint {
                bucket.footprint &+= footprint
            } else {
                bucket.unreadable += 1
            }
            if let cpu = cpuPercentByPID[sample.pid] {
                bucket.cpu = (bucket.cpu ?? 0) + cpu
            }
            bucket.pids.append(sample.pid)
            buckets[key.id] = bucket
        }
        return buckets.values
            .map { $0.group() }
            .sorted { lhs, rhs in
                if lhs.footprint == rhs.footprint { return lhs.name < rhs.name }
                return lhs.footprint > rhs.footprint
            }
    }

    static func resolve(_ sample: ProcessSample, byPID: [Int32: ProcessSample]) -> GroupKey {
        let own = preliminary(sample)
        if own.id.hasPrefix("app:") || own.id == "system" { return own }
        let helper = sample.name.range(of: "helper", options: .caseInsensitive) != nil
        guard own.category == .vm || helper else { return own }
        var parent = sample.ppid
        var steps = 0
        while parent > 0, steps < 8, let ancestor = byPID[parent] {
            let key = preliminary(ancestor)
            if key.id.hasPrefix("app:") || key.category == .vm { return key }
            parent = ancestor.ppid
            steps += 1
        }
        return own
    }

    static func preliminary(_ sample: ProcessSample) -> GroupKey {
        if sample.pid == 0 || sample.name == "kernel_task" {
            return GroupKey(id: "system", name: "시스템", category: .system)
        }
        if let bundleName = BundlePath.bundleFileName(sample.path) {
            let name = URL(fileURLWithPath: bundleName).deletingPathExtension().lastPathComponent
            return GroupKey(
                id: "app:\(bundleName)",
                name: name,
                category: category(name: name, path: sample.path, bundled: true)
            )
        }
        let executable = URL(fileURLWithPath: sample.path).lastPathComponent
        let name = Self.readableName(executable: executable, processName: sample.name)
        if isVirtualMachine(name, sample.path) || isVirtualMachine(sample.name, sample.path) {
            return GroupKey(id: "vm:\(name.lowercased())", name: name, category: .vm)
        }
        if isSystem(sample) {
            return GroupKey(id: "system", name: "시스템", category: .system)
        }
        return GroupKey(id: "proc:\(name)", name: name, category: .other)
    }

    static func readableName(executable: String, processName: String) -> String {
        if executable == "com.apple.Virtualization.VirtualMachine" { return "Virtual Machine" }
        if !executable.isEmpty { return executable }
        if !processName.isEmpty { return processName }
        return "알 수 없음"
    }

    static func isSystem(_ sample: ProcessSample) -> Bool {
        if sample.pid == 0 || sample.name == "kernel_task" { return true }
        if sample.uid != 0 { return false }
        if BundlePath.outermostApp(sample.path) != nil { return false }
        if sample.path.isEmpty { return true }
        let prefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/lib/", "/sbin/", "/Library/Apple/"]
        return prefixes.contains { sample.path.hasPrefix($0) }
    }

    static func isVirtualMachine(_ name: String, _ path: String) -> Bool {
        let tokens = Set(tokenize(name + " " + path))
        let words: Set<String> = [
            "docker", "colima", "lima", "limactl", "qemu", "utm", "vmware",
            "parallels", "podman", "virtualization"
        ]
        return !tokens.isDisjoint(with: words) || tokens.contains { $0.hasPrefix("qemu") }
    }

    static func tokenize(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func category(name: String, path: String, bundled: Bool) -> ProcessCategory {
        let hay = (name + " " + path).lowercased()
        if isVirtualMachine(name, path) { return .vm }
        if ["google chrome", "chrome", "safari", "firefox", "chromium", "brave", "orion", "vivaldi", "microsoft edge"]
            .contains(where: { hay.contains($0) }) || hay.contains("/arc.app") || name.caseInsensitiveCompare("Arc") == .orderedSame {
            return .browser
        }
        if ["cursor", "visual studio code", "xcode", "iterm", "warp", "ghostty", "zed"].contains(where: { hay.contains($0) })
            || hay.contains("/code.app") || hay.contains("/terminal.app") {
            return .developer
        }
        return bundled ? .app : .other
    }
}

struct GroupKey: Equatable {
    var id: String
    var name: String
    var category: ProcessCategory
}

private struct Accumulator {
    var key: GroupKey
    var footprint: UInt64 = 0
    var cpu: Double?
    var pids: [Int32] = []
    var unreadable = 0

    func group() -> ProcessGroup {
        ProcessGroup(
            id: key.id,
            name: key.name,
            category: key.category,
            footprint: footprint,
            cpuPercent: cpu,
            childCount: pids.count,
            pids: pids,
            unreadableCount: unreadable
        )
    }
}
