import Foundation

/// Columns shown in the process list. Path, arguments, and the working directory
/// stay in the info window.
public enum ProcessListColumns {
    public static let specs: [(id: String, title: String)] = [
        ("name", "Name"),
        ("pid", "PID"),
        ("user", "User"),
        ("memory", "Memory"),
        ("cpu", "CPU"),
        ("elapsed", "Elapsed")
    ]

    public static var identifiers: [String] { specs.map(\.id) }
}

public struct ProcessTreeUsage: Equatable, Sendable {
    public var footprint: UInt64?
    public var cpuPercent: Double?

    public init(footprint: UInt64?, cpuPercent: Double?) {
        self.footprint = footprint
        self.cpuPercent = cpuPercent
    }
}

public struct ProcessTreeNode: Equatable, Sendable {
    public var member: GroupMember
    public var children: [ProcessTreeNode]
    /// 자기 자신과 모든 자손의 합. 읽을 수 있는 값이 하나도 없으면 nil.
    public var totalFootprint: UInt64?
    public var totalCPU: Double?

    public init(
        member: GroupMember,
        children: [ProcessTreeNode],
        totalFootprint: UInt64?,
        totalCPU: Double?
    ) {
        self.member = member
        self.children = children
        self.totalFootprint = totalFootprint
        self.totalCPU = totalCPU
    }

    /// 접힌 부모만 자손을 포함한 합계를 쓴다. 잎은 항상 자신의 값이다.
    public func usage(includingDescendants: Bool) -> ProcessTreeUsage {
        if includingDescendants, !children.isEmpty {
            return ProcessTreeUsage(footprint: totalFootprint, cpuPercent: totalCPU)
        }
        return ProcessTreeUsage(footprint: member.footprint, cpuPercent: member.cpuPercent)
    }
}

public enum ProcessTree {
    /// ppid로 묶는다. 부모가 이 목록에 없거나 자기 자신이면 최상위다.
    /// 정렬은 같은 부모 아래 형제에게만 적용한다.
    public static func build(_ members: [GroupMember], sort: MemberSort) -> [ProcessTreeNode] {
        var unique: [GroupMember] = []
        var seen = Set<Int32>()
        for member in members where seen.insert(member.pid).inserted {
            unique.append(member)
        }
        let parentOf = acyclicParents(unique)
        var kids: [Int32: [GroupMember]] = [:]
        var roots: [GroupMember] = []
        for member in unique {
            if let parent = parentOf[member.pid] {
                kids[parent, default: []].append(member)
            } else {
                roots.append(member)
            }
        }
        func make(_ member: GroupMember, visiting: Set<Int32>) -> ProcessTreeNode {
            let children: [ProcessTreeNode]
            if visiting.contains(member.pid) {
                children = []
            } else {
                let next = visiting.union([member.pid])
                children = (kids[member.pid] ?? []).map { make($0, visiting: next) }
            }
            return ProcessTreeNode(
                member: member,
                children: children,
                totalFootprint: sum(member.footprint, children.map(\.totalFootprint)),
                totalCPU: sum(member.cpuPercent, children.map(\.totalCPU))
            )
        }
        return sortSiblings(roots.map { make($0, visiting: []) }, sort: sort)
    }

    /// Memory and CPU compare the aggregate of each sibling, whether or not it is expanded.
    /// Path and elapsed stay on the process itself. Name and PID break ties.
    private static func sortSiblings(_ nodes: [ProcessTreeNode], sort: MemberSort) -> [ProcessTreeNode] {
        let ordered = nodes.sorted { lhs, rhs in
            if let compared = comesBefore(lhs, rhs, sort: sort) { return compared }
            if lhs.member.name != rhs.member.name { return lhs.member.name < rhs.member.name }
            return lhs.member.pid < rhs.member.pid
        }
        return ordered.map { node in
            var copy = node
            copy.children = sortSiblings(node.children, sort: sort)
            return copy
        }
    }

    private static func comesBefore(_ lhs: ProcessTreeNode, _ rhs: ProcessTreeNode, sort: MemberSort) -> Bool? {
        switch sort.order {
        case .memory:
            let left = lhs.totalFootprint ?? 0
            let right = rhs.totalFootprint ?? 0
            if left == right { return nil }
            return sort.ascending ? left < right : left > right
        case .cpu:
            let left = lhs.totalCPU ?? -1
            let right = rhs.totalCPU ?? -1
            if left == right { return nil }
            return sort.ascending ? left < right : left > right
        case .path:
            let order = lhs.member.path.localizedStandardCompare(rhs.member.path)
            if order == .orderedSame { return nil }
            return sort.ascending ? order == .orderedAscending : order == .orderedDescending
        case .elapsed:
            switch (lhs.member.startedAt, rhs.member.startedAt) {
            case let (left?, right?) where left != right:
                return sort.ascending ? left > right : left < right
            case (nil, .some):
                return false
            case (.some, nil):
                return true
            default:
                return nil
            }
        }
    }

    /// Parents to expand so `visibleDepth` levels are on screen.
    /// Depth 2 expands only the roots: their children show, grandchildren stay collapsed.
    public static func initiallyExpanded(_ nodes: [ProcessTreeNode], visibleDepth: Int = 2) -> Set<Int32> {
        var expanded = Set<Int32>()
        func walk(_ nodes: [ProcessTreeNode], depth: Int) {
            guard depth < visibleDepth else { return }
            for node in nodes where !node.children.isEmpty {
                expanded.insert(node.member.pid)
                walk(node.children, depth: depth + 1)
            }
        }
        walk(nodes, depth: 1)
        return expanded
    }

    /// Ancestors from the root down to the parent of `pid`. Nil when `pid` is not in the tree.
    /// An empty array means the process is a root, so nothing needs expanding.
    public static func ancestorPIDs(of pid: Int32, in nodes: [ProcessTreeNode]) -> [Int32]? {
        func walk(_ nodes: [ProcessTreeNode], chain: [Int32]) -> [Int32]? {
            for node in nodes {
                if node.member.pid == pid { return chain }
                if let found = walk(node.children, chain: chain + [node.member.pid]) {
                    return found
                }
            }
            return nil
        }
        return walk(nodes, chain: [])
    }

    public static func expandablePIDs(_ nodes: [ProcessTreeNode]) -> Set<Int32> {
        var ids = Set<Int32>()
        func walk(_ nodes: [ProcessTreeNode]) {
            for node in nodes where !node.children.isEmpty {
                ids.insert(node.member.pid)
                walk(node.children)
            }
        }
        walk(nodes)
        return ids
    }

    /// 순환이 생기면 그 노드를 최상위로 올려 트리가 유한하게 남게 한다.
    private static func acyclicParents(_ members: [GroupMember]) -> [Int32: Int32] {
        let ids = Set(members.map(\.pid))
        var parentOf: [Int32: Int32] = [:]
        for member in members where member.ppid != member.pid && ids.contains(member.ppid) {
            parentOf[member.pid] = member.ppid
        }
        for member in members {
            var seen: Set<Int32> = []
            var cursor = member.pid
            while let parent = parentOf[cursor] {
                if !seen.insert(cursor).inserted || seen.contains(parent) {
                    parentOf[member.pid] = nil
                    break
                }
                cursor = parent
            }
        }
        return parentOf
    }

    private static func sum<T: AdditiveArithmetic>(_ own: T?, _ descendants: [T?]) -> T? {
        var any = false
        var total = T.zero
        for value in [own] + descendants {
            guard let value else { continue }
            any = true
            total += value
        }
        return any ? total : nil
    }
}

/// How a memory or CPU cell reads. An expanded parent keeps its own value and
/// adds the aggregate in parentheses. A collapsed parent shows only the aggregate.
public struct ProcessTreeMeter: Equatable, Sendable {
    public var primary: String
    public var aggregate: String?

    public init(primary: String, aggregate: String?) {
        self.primary = primary
        self.aggregate = aggregate
    }
}

public enum ProcessTreeMeterFormat {
    public static func memory(_ node: ProcessTreeNode, expanded: Bool) -> ProcessTreeMeter {
        reading(
            own: node.member.footprint.map(ByteFormat.string) ?? "Unreadable",
            total: node.totalFootprint.map(ByteFormat.string) ?? "Unreadable",
            hasChildren: !node.children.isEmpty,
            expanded: expanded
        )
    }

    public static func cpu(_ node: ProcessTreeNode, expanded: Bool) -> ProcessTreeMeter {
        reading(
            own: node.member.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—",
            total: node.totalCPU.map { String(format: "%.1f%%", $0) } ?? "—",
            hasChildren: !node.children.isEmpty,
            expanded: expanded
        )
    }

    static func reading(own: String, total: String, hasChildren: Bool, expanded: Bool) -> ProcessTreeMeter {
        guard hasChildren else { return ProcessTreeMeter(primary: own, aggregate: nil) }
        if expanded { return ProcessTreeMeter(primary: own, aggregate: "(\(total))") }
        return ProcessTreeMeter(primary: total, aggregate: nil)
    }
}

/// Search keeps a matching process and every ancestor. Unrelated branches are dropped.
public enum ProcessTreeFilter {
    public static func keepingMatches(_ nodes: [ProcessTreeNode], query: String) -> [ProcessTreeNode] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nodes }
        return nodes.compactMap { keep($0, needle: needle) }
    }

    private static func keep(_ node: ProcessTreeNode, needle: String) -> ProcessTreeNode? {
        let children = node.children.compactMap { keep($0, needle: needle) }
        guard matches(node.member, needle: needle) || !children.isEmpty else { return nil }
        var copy = node
        copy.children = children
        return copy
    }

    private static func matches(_ member: GroupMember, needle: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if member.name.range(of: needle, options: options) != nil { return true }
        if String(member.pid).range(of: needle, options: options) != nil { return true }
        if !member.path.isEmpty, member.path.range(of: needle, options: options) != nil { return true }
        if let subtitle = member.subtitle, !subtitle.isEmpty,
           subtitle.range(of: needle, options: options) != nil {
            return true
        }
        if let arguments = member.arguments {
            if arguments.contains(where: { $0.range(of: needle, options: options) != nil }) {
                return true
            }
        }
        return false
    }
}
