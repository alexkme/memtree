import Foundation

/// Columns shown in the process list. Path and arguments stay in the info window.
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

public enum ProcessListStyle: String, Equatable, Sendable {
    case list
    case tree

    public static let storageKey = "processListStyle"

    public static func resolved(_ stored: String?) -> ProcessListStyle {
        guard let stored, let style = ProcessListStyle(rawValue: stored) else { return .list }
        return style
    }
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
                children = GroupDetail.ordered(kids[member.pid] ?? [], sort: sort).map { make($0, visiting: next) }
            }
            return ProcessTreeNode(
                member: member,
                children: children,
                totalFootprint: sum(member.footprint, children.map(\.totalFootprint)),
                totalCPU: sum(member.cpuPercent, children.map(\.totalCPU))
            )
        }
        return GroupDetail.ordered(roots, sort: sort).map { make($0, visiting: []) }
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
