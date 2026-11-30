import Foundation

public enum ProcessTreeSort: String, Equatable, Sendable {
    case mem
    case cpu
    case pid
}

public enum ProcessTreeSelector: Equatable, Sendable {
    case pid(Int32)
    case name(String)

    public var label: String {
        switch self {
        case .pid(let pid):
            return String(pid)
        case .name(let name):
            return name
        }
    }
}

public enum ProcessTreeRender: Equatable, Sendable {
    case text(String)
    case notFound(String)
}

public enum ProcessTreeFormat {
    /// 표시 이름, 실행 파일 이름, 어댑터 자막이 부분 일치하면 고른다.
    /// 조상이 이미 맞으면 그 자손은 따로 올리지 않는다.
    public static func select(_ nodes: [ProcessTreeNode], selector: ProcessTreeSelector) -> [ProcessTreeNode] {
        switch selector {
        case .pid(let pid):
            return find(pid, in: nodes).map { [$0] } ?? []
        case .name(let query):
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty else { return [] }
            return outermost(nodes, needle: needle)
        }
    }

    /// 형제는 합계로 정렬하고, 깊이 제한과 작은 하위 트리는 보여 주는 노드만 걷어 낸다.
    /// 숨긴 자손도 부모 합계에는 그대로 남는다.
    public static func arrange(
        _ nodes: [ProcessTreeNode],
        sort: ProcessTreeSort,
        depth: Int?,
        minimumMemory: UInt64?
    ) -> [ProcessTreeNode] {
        prune(sorted(nodes, sort: sort), depthLeft: depth, minimumMemory: minimumMemory)
    }

    public static func text(_ nodes: [ProcessTreeNode], color: Bool) -> String {
        var rows: [TreeColumns] = []
        func walk(_ nodes: [ProcessTreeNode], ancestorsLast: [Bool]) {
            for (index, node) in nodes.enumerated() {
                let isLast = index == nodes.count - 1
                var prefix = ""
                for ancestorLast in ancestorsLast {
                    prefix += ancestorLast ? "   " : "│  "
                }
                prefix += isLast ? "└─ " : "├─ "
                rows.append(columns(prefix: prefix, node: node))
                walk(node.children, ancestorsLast: ancestorsLast + [isLast])
            }
        }
        walk(nodes, ancestorsLast: [])
        if rows.isEmpty { return "No processes to show." }
        return aligned(rows, color: color)
    }

    public static func json(
        _ nodes: [ProcessTreeNode],
        sort: ProcessTreeSort,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        let data: [String: Any] = [
            "memoryMetric": CLIJSON.memoryMetric,
            "processes": nodes.map(row),
            "sort": sort.rawValue
        ]
        return CLIJSON.success(command: "tree", data: data, toolVersion: toolVersion, now: now)
    }

    private struct TreeColumns {
        var pid: String
        var own: String
        var total: String
        var cpu: String
        var prefix: String
        var name: String
    }

    private static func columns(prefix: String, node: ProcessTreeNode) -> TreeColumns {
        TreeColumns(
            pid: String(node.member.pid),
            own: node.member.footprint.map(ByteFormat.string) ?? "-",
            total: node.totalFootprint.map(ByteFormat.string) ?? "-",
            cpu: node.member.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "-",
            prefix: prefix,
            name: node.member.name
        )
    }

    private static func aligned(_ rows: [TreeColumns], color: Bool) -> String {
        let header = TreeColumns(pid: "PID", own: "SELF", total: "TOTAL", cpu: "CPU", prefix: "", name: "NAME")
        let all = [header] + rows
        func width(_ value: (TreeColumns) -> String) -> Int {
            all.map { value($0).count }.max() ?? 0
        }
        let pidWidth = width(\.pid)
        let ownWidth = width(\.own)
        let totalWidth = width(\.total)
        let cpuWidth = width(\.cpu)
        func pad(_ value: String, _ width: Int) -> String {
            String(repeating: " ", count: max(0, width - value.count)) + value
        }
        return all.enumerated().map { index, row in
            let metrics = "\(pad(row.pid, pidWidth))  \(pad(row.own, ownWidth))  \(pad(row.total, totalWidth))  \(pad(row.cpu, cpuWidth))  "
            let mark: String
            if color, index > 0, !row.prefix.isEmpty {
                mark = "\u{001B}[2m\(row.prefix)\u{001B}[0m"
            } else {
                mark = row.prefix
            }
            return metrics + mark + row.name
        }.joined(separator: "\n")
    }

    private static func row(_ node: ProcessTreeNode) -> [String: Any] {
        [
            "children": node.children.map(row),
            "cpuPercent": decimal(node.member.cpuPercent),
            "memoryBytes": number(node.member.footprint),
            "name": node.member.name,
            "pid": node.member.pid,
            "ppid": node.member.ppid,
            "totalCPU": decimal(node.totalCPU),
            "totalMemoryBytes": number(node.totalFootprint)
        ]
    }

    private static func number(_ value: UInt64?) -> Any {
        value.map { NSNumber(value: $0) } ?? NSNull()
    }

    private static func decimal(_ value: Double?) -> Any {
        guard let value else { return NSNull() }
        return NSDecimalNumber(string: String(format: "%.1f", value))
    }

    private static func find(_ pid: Int32, in nodes: [ProcessTreeNode]) -> ProcessTreeNode? {
        for node in nodes {
            if node.member.pid == pid { return node }
            if let found = find(pid, in: node.children) { return found }
        }
        return nil
    }

    private static func outermost(_ nodes: [ProcessTreeNode], needle: String) -> [ProcessTreeNode] {
        var result: [ProcessTreeNode] = []
        for node in nodes {
            if matches(node.member, needle: needle) {
                result.append(node)
            } else {
                result.append(contentsOf: outermost(node.children, needle: needle))
            }
        }
        return result
    }

    private static func matches(_ member: GroupMember, needle: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if member.name.range(of: needle, options: options) != nil { return true }
        let executable = executableName(member.path)
        if !executable.isEmpty, executable.range(of: needle, options: options) != nil { return true }
        if let subtitle = member.subtitle, !subtitle.isEmpty,
           subtitle.range(of: needle, options: options) != nil {
            return true
        }
        return false
    }

    private static func executableName(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private static func sorted(_ nodes: [ProcessTreeNode], sort: ProcessTreeSort) -> [ProcessTreeNode] {
        nodes.sorted { comesBefore($0, $1, sort: sort) }.map { node in
            var copy = node
            copy.children = sorted(node.children, sort: sort)
            return copy
        }
    }

    private static func comesBefore(_ lhs: ProcessTreeNode, _ rhs: ProcessTreeNode, sort: ProcessTreeSort) -> Bool {
        switch sort {
        case .mem:
            let left = lhs.totalFootprint ?? 0
            let right = rhs.totalFootprint ?? 0
            if left != right { return left > right }
        case .cpu:
            let left = lhs.totalCPU ?? -1
            let right = rhs.totalCPU ?? -1
            if left != right { return left > right }
        case .pid:
            if lhs.member.pid != rhs.member.pid { return lhs.member.pid < rhs.member.pid }
        }
        if lhs.member.name != rhs.member.name { return lhs.member.name < rhs.member.name }
        return lhs.member.pid < rhs.member.pid
    }

    private static func prune(
        _ nodes: [ProcessTreeNode],
        depthLeft: Int?,
        minimumMemory: UInt64?
    ) -> [ProcessTreeNode] {
        var kept: [ProcessTreeNode] = []
        for node in nodes {
            if let minimumMemory, let total = node.totalFootprint, total < minimumMemory {
                continue
            }
            var copy = node
            if let depthLeft {
                if depthLeft <= 1 {
                    copy.children = []
                } else {
                    copy.children = prune(node.children, depthLeft: depthLeft - 1, minimumMemory: minimumMemory)
                }
            } else {
                copy.children = prune(node.children, depthLeft: nil, minimumMemory: minimumMemory)
            }
            kept.append(copy)
        }
        return kept
    }
}

public enum ProcessTreeReport {
    public static func render(
        members: [GroupMember],
        selector: ProcessTreeSelector?,
        sort: ProcessTreeSort,
        depth: Int?,
        minimumMemory: UInt64?,
        json: Bool,
        color: Bool,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> ProcessTreeRender {
        let built = ProcessTree.build(members, sort: MemberSort(order: .memory, ascending: false))
        let chosen: [ProcessTreeNode]
        if let selector {
            chosen = ProcessTreeFormat.select(built, selector: selector)
            if chosen.isEmpty { return .notFound(selector.label) }
        } else {
            chosen = built
        }
        let viewed = ProcessTreeFormat.arrange(
            chosen,
            sort: sort,
            depth: depth,
            minimumMemory: minimumMemory
        )
        if json {
            return .text(ProcessTreeFormat.json(viewed, sort: sort, toolVersion: toolVersion, now: now))
        }
        return .text(ProcessTreeFormat.text(viewed, color: color))
    }
}
