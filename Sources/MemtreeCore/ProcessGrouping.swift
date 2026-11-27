import Foundation

public struct ProcessSample: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var name: String
    public var path: String
    public var footprint: UInt64?
    public var cpuNanos: UInt64?
    public var startedAt: Date?
    /// 어댑터가 만든 표시 이름. 없으면 실행 파일 이름을 그대로 쓴다.
    public var displayName: String?
    /// 표시 이름 옆에서 볼 원래 실행 파일 이름.
    public var subtitle: String?

    public init(
        pid: Int32,
        ppid: Int32,
        uid: UInt32,
        name: String,
        path: String,
        footprint: UInt64?,
        cpuNanos: UInt64? = nil,
        startedAt: Date? = nil,
        displayName: String? = nil,
        subtitle: String? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.path = path
        self.footprint = footprint
        self.cpuNanos = cpuNanos
        self.startedAt = startedAt
        self.displayName = displayName
        self.subtitle = subtitle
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

public struct GroupMember: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var name: String
    public var path: String
    public var footprint: UInt64?
    public var cpuPercent: Double?
    public var startedAt: Date?
    /// argv. nil이면 아직 읽지 않았거나 권한이 없다.
    public var arguments: [String]?
    /// 원래 실행 파일 이름. 이름 열 툴팁과 검색에 쓴다.
    public var subtitle: String?

    public init(
        pid: Int32,
        ppid: Int32 = 0,
        uid: UInt32,
        name: String,
        path: String,
        footprint: UInt64?,
        cpuPercent: Double?,
        startedAt: Date? = nil,
        arguments: [String]? = nil,
        subtitle: String? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.path = path
        self.footprint = footprint
        self.cpuPercent = cpuPercent
        self.startedAt = startedAt
        self.arguments = arguments
        self.subtitle = subtitle
    }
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
    public var members: [GroupMember]

    public init(
        id: String,
        name: String,
        category: ProcessCategory,
        footprint: UInt64,
        cpuPercent: Double?,
        childCount: Int,
        pids: [Int32],
        unreadableCount: Int,
        members: [GroupMember] = []
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.footprint = footprint
        self.cpuPercent = cpuPercent
        self.childCount = childCount
        self.pids = pids
        self.unreadableCount = unreadableCount
        self.members = members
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
            let memberName: String
            if let displayName = sample.displayName, !displayName.isEmpty {
                memberName = displayName
            } else if sample.name.isEmpty {
                memberName = readableName(executable: executableName(sample.path), processName: sample.name)
            } else {
                memberName = sample.name
            }
            bucket.members.append(
                GroupMember(
                    pid: sample.pid,
                    ppid: sample.ppid,
                    uid: sample.uid,
                    name: memberName,
                    path: sample.path,
                    footprint: sample.footprint,
                    cpuPercent: cpuPercentByPID[sample.pid],
                    startedAt: sample.startedAt,
                    subtitle: sample.subtitle
                )
            )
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
        if let named = namedKey(sample) { return named }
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
            return GroupKey(id: "system", name: "System", category: .system)
        }
        if let bundleName = BundlePath.bundleFileName(sample.path) {
            let name = URL(fileURLWithPath: bundleName).deletingPathExtension().lastPathComponent
            return GroupKey(
                id: "app:\(bundleName)",
                name: name,
                category: category(name: name, path: sample.path, bundled: true)
            )
        }
        // 빈 경로는 현재 작업 폴더로 풀리므로, 읽지 못한 프로세스가 그 폴더 이름으로 묶이면 안 된다.
        let executable = executableName(sample.path)
        let name = Self.readableName(executable: executable, processName: sample.name)
        if isVirtualMachine(name, sample.path) || isVirtualMachine(sample.name, sample.path) {
            return GroupKey(id: "vm:\(name.lowercased())", name: name, category: .vm)
        }
        if isSystem(sample) {
            return GroupKey(id: "system", name: "System", category: .system)
        }
        return GroupKey(id: "proc:\(name)", name: name, category: .other)
    }

    /// 어댑터가 붙인 이름은 묶음 앱 안이어도 트리맵 칸 이름이 된다.
    static func namedKey(_ sample: ProcessSample) -> GroupKey? {
        guard let displayName = sample.displayName, !displayName.isEmpty else { return nil }
        return GroupKey(
            id: "named:\(displayName)",
            name: displayName,
            category: category(name: displayName, path: sample.path, bundled: false)
        )
    }

    static func executableName(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    static func readableName(executable: String, processName: String) -> String {
        if executable == "com.apple.Virtualization.VirtualMachine" { return "Virtual Machine" }
        if !executable.isEmpty { return executable }
        if !processName.isEmpty { return processName }
        return "Unknown"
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
    var members: [GroupMember] = []

    func group() -> ProcessGroup {
        ProcessGroup(
            id: key.id,
            name: key.name,
            category: key.category,
            footprint: footprint,
            cpuPercent: cpu,
            childCount: pids.count,
            pids: pids,
            unreadableCount: unreadable,
            members: members
        )
    }
}
