import Foundation

public struct TreemapItem: Equatable, Sendable {
    public var id: String
    public var name: String
    public var value: Double
    public var category: ProcessCategory
    public var childCount: Int
    public var pid: Int32?
    public var isOther: Bool

    public init(
        id: String,
        name: String,
        value: Double,
        category: ProcessCategory,
        childCount: Int,
        pid: Int32?,
        isOther: Bool = false
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.category = category
        self.childCount = childCount
        self.pid = pid
        self.isOther = isOther
    }
}

public enum TreemapMode: String, Equatable, Sendable {
    case memory
    case cpu
}

public enum TreemapCount {
    public static let minimum = 8
    public static let maximum = 200
    public static let coefficient = 0.04
    public static let minimumCoefficient = 0.02
    public static let maximumCoefficient = 0.12

    public static func clampedCoefficient(_ value: Double) -> Double {
        guard value.isFinite else { return coefficient }
        return min(maximumCoefficient, max(minimumCoefficient, value))
    }

    /// 창 면적의 제곱근에 계수를 곱한 뒤, 한 화면에 둘 칸 수로 반올림한다.
    public static func dynamicCount(area: Double, coefficient: Double) -> Int {
        guard area > 0 else { return TreemapPaging.pageSize }
        let raw = sqrt(area) * clampedCoefficient(coefficient)
        return min(maximum, max(minimum, Int(raw.rounded())))
    }
}

public enum TreemapPaging {
    public static let pageSize = 20
    public static let pageSizeChoices = [20, 40, 60, 80, 100]

    public static func normalizedPageSize(_ value: Int) -> Int {
        pageSizeChoices.contains(value) ? value : pageSize
    }

    public static func items(groups: [ProcessGroup], mode: TreemapMode) -> [TreemapItem] {
        let sorted: [ProcessGroup]
        switch mode {
        case .memory:
            sorted = groups.sorted { $0.footprint > $1.footprint }
        case .cpu:
            sorted = groups.sorted { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }
        }
        return sorted.compactMap { group in
            let value: Double
            switch mode {
            case .memory: value = Double(group.footprint)
            case .cpu: value = group.cpuPercent ?? 0
            }
            guard value > 0 else { return nil }
            return TreemapItem(
                id: group.id,
                name: group.name,
                value: value,
                category: group.category,
                childCount: group.childCount,
                pid: group.pids.count == 1 ? group.pids[0] : nil,
                isOther: false
            )
        }
    }

    public static func page(items: [TreemapItem], offset: Int, pageSize: Int = TreemapPaging.pageSize) -> [TreemapItem] {
        let size = max(1, pageSize)
        let ranked = items.filter { !$0.isOther && $0.value > 0 }.sorted { $0.value > $1.value }
        guard offset >= 0, offset < ranked.count else { return [] }
        let end = min(offset + size, ranked.count)
        var visible = Array(ranked[offset..<end])
        if end < ranked.count {
            let rest = ranked[end...]
            visible.append(
                TreemapItem(
                    id: "other",
                    name: "Other",
                    value: rest.reduce(0) { $0 + $1.value },
                    category: .other,
                    childCount: rest.reduce(0) { $0 + $1.childCount },
                    pid: nil,
                    isOther: true
                )
            )
        }
        return visible
    }

    public static func breadcrumbs(offset: Int, pageSize: Int = TreemapPaging.pageSize) -> [(title: String, offset: Int)] {
        let size = max(1, pageSize)
        var crumbs = [(title: "All", offset: 0)]
        var cursor = size
        let clamped = max(0, offset)
        while cursor <= clamped {
            crumbs.append((title: "\(cursor + 1)–\(cursor + size)", offset: cursor))
            cursor += size
        }
        return crumbs
    }
}

public enum TopFormat {
    public static func text(groups: [ProcessGroup], sort: TopSort) -> String {
        let ranked = ordered(groups, sort: sort)
        let items = TreemapPaging.items(groups: ranked, mode: sort == .cpu ? .cpu : .memory)
        let page = TreemapPaging.page(items: items, offset: 0)
        guard !page.isEmpty else { return "No processes to show.\n" }
        var lines = ["Rank  Name  Value  Share  Processes"]
        let total = items.reduce(0) { $0 + $1.value }
        for (index, item) in page.enumerated() {
            let share = total > 0 ? item.value / total * 100 : 0
            let value = sort == .cpu
                ? String(format: "%.1f%%", item.value)
                : ByteFormat.string(UInt64(item.value))
            let rank = item.isOther ? "Other" : "\(index + 1)"
            lines.append("\(rank)  \(item.name)  \(value)  \(Int(share.rounded()))%  \(item.childCount)")
        }
        let unreadable = groups.reduce(0) { $0 + $1.unreadableCount }
        if unreadable > 0 {
            lines.append("\(unreadable) unreadable processes were counted as 0.")
        }
        return lines.joined(separator: "\n")
    }

    public static func json(groups: [ProcessGroup], sort: TopSort) -> String {
        let ranked = ordered(groups, sort: sort)
        let rows: [[String: Any]] = ranked.map { group in
            [
                "category": group.category.rawValue,
                "childCount": group.childCount,
                "cpuPercent": group.cpuPercent.map { NSDecimalNumber(string: String(format: "%.1f", $0)) } ?? NSNull(),
                "footprint": group.footprint,
                "id": group.id,
                "members": GroupDetail.memberRows(group.members, sort: sort),
                "name": group.name,
                "unreadableCount": group.unreadableCount
            ]
        }
        let object: [String: Any] = ["count": ranked.count, "groups": rows, "sort": sort.rawValue]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func ordered(_ groups: [ProcessGroup], sort: TopSort) -> [ProcessGroup] {
        switch sort {
        case .memory:
            return groups.sorted { $0.footprint > $1.footprint }
        case .cpu:
            return groups.sorted { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }
        }
    }
}

public enum GroupLookup: Equatable, Sendable {
    case found(ProcessGroup)
    case missing
    case ambiguous([String])
}

public enum MemberOrder: Equatable, Sendable {
    case memory
    case cpu
    case path
    case elapsed
}

public struct MemberSort: Equatable, Sendable {
    public var order: MemberOrder
    public var ascending: Bool

    public init(order: MemberOrder, ascending: Bool) {
        self.order = order
        self.ascending = ascending
    }

    public static func matching(_ sort: TopSort) -> MemberSort {
        switch sort {
        case .memory: return MemberSort(order: .memory, ascending: false)
        case .cpu: return MemberSort(order: .cpu, ascending: false)
        }
    }

    public var columnKey: String {
        switch order {
        case .memory: return "memory"
        case .cpu: return "cpu"
        case .path: return "path"
        case .elapsed: return "elapsed"
        }
    }
}

public enum GroupDetail {
    public static func ordered(_ members: [GroupMember], sort: TopSort) -> [GroupMember] {
        ordered(members, sort: MemberSort.matching(sort))
    }

    public static func ordered(_ members: [GroupMember], sort: MemberSort) -> [GroupMember] {
        members.sorted { lhs, rhs in
            if let compared = compare(lhs, rhs, sort: sort) { return compared }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.pid < rhs.pid
        }
    }

    private static func compare(_ lhs: GroupMember, _ rhs: GroupMember, sort: MemberSort) -> Bool? {
        switch sort.order {
        case .memory:
            let left = lhs.footprint ?? 0
            let right = rhs.footprint ?? 0
            if left == right { return nil }
            return sort.ascending ? left < right : left > right
        case .cpu:
            let left = lhs.cpuPercent ?? -1
            let right = rhs.cpuPercent ?? -1
            if left == right { return nil }
            return sort.ascending ? left < right : left > right
        case .path:
            let order = lhs.path.localizedStandardCompare(rhs.path)
            if order == .orderedSame { return nil }
            return sort.ascending ? order == .orderedAscending : order == .orderedDescending
        case .elapsed:
            switch (lhs.startedAt, rhs.startedAt) {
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

    public static func lookup(_ groups: [ProcessGroup], query: String) -> GroupLookup {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return .missing }
        if let exact = groups.first(where: { $0.name.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return .found(exact)
        }
        let partial = groups.filter {
            $0.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        if partial.count == 1 { return .found(partial[0]) }
        if partial.isEmpty { return .missing }
        return .ambiguous(partial.map(\.name).sorted())
    }

    public static func presented(_ members: [GroupMember], sort: TopSort) -> [GroupMember] {
        presented(members, sort: MemberSort.matching(sort))
    }

    public static func presented(_ members: [GroupMember], sort: MemberSort) -> [GroupMember] {
        ordered(members, sort: sort).map { member in
            var copy = member
            copy.arguments = ProcessArguments.argv(pid: member.pid)
            return copy
        }
    }

    public static func text(group: ProcessGroup, sort: TopSort) -> String {
        let rows = presented(group.members, sort: sort)
        let total = sort == .cpu
            ? String(format: "%.1f%%", group.cpuPercent ?? 0)
            : ByteFormat.string(group.footprint)
        var lines = ["\(group.name)  \(total)  \(group.childCount) processes", "PID  Name  User  Memory  CPU  Elapsed  Path  Arguments"]
        if rows.isEmpty {
            lines.append("No processes to show.")
        }
        for member in rows {
            let memory = member.footprint.map(ByteFormat.string) ?? "Unreadable"
            let cpu = member.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—"
            let user = AccountName.display(uid: member.uid)
            let elapsed = ElapsedFormat.string(since: member.startedAt)
            lines.append("\(member.pid)  \(member.name)  \(user)  \(memory)  \(cpu)  \(elapsed)  \(member.path)  \(ProcessArguments.display(member.arguments))")
        }
        if group.unreadableCount > 0 {
            lines.append("\(group.unreadableCount) unreadable processes were counted as 0.")
        }
        return lines.joined(separator: "\n")
    }

    public static func json(group: ProcessGroup, sort: TopSort) -> String {
        let object: [String: Any] = [
            "cpuPercent": group.cpuPercent.map { NSDecimalNumber(string: String(format: "%.1f", $0)) } ?? NSNull(),
            "footprint": group.footprint,
            "id": group.id,
            "members": memberRows(presented(group.members, sort: sort), sort: sort),
            "name": group.name,
            "sort": sort.rawValue,
            "unreadableCount": group.unreadableCount
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    static func memberRows(_ members: [GroupMember], sort: TopSort) -> [[String: Any]] {
        ordered(members, sort: sort).map { member in
            var row: [String: Any] = [
                "cpuPercent": member.cpuPercent.map { NSDecimalNumber(string: String(format: "%.1f", $0)) } ?? NSNull(),
                "footprint": member.footprint.map { NSNumber(value: $0) } ?? NSNull(),
                "name": member.name,
                "path": member.path,
                "pid": member.pid,
                "ppid": member.ppid,
                "startedAt": member.startedAt.map { NSNumber(value: $0.timeIntervalSince1970) } ?? NSNull(),
                "uid": member.uid,
                "user": AccountName.display(uid: member.uid)
            ]
            if let arguments = member.arguments {
                row["arguments"] = arguments
            }
            return row
        }
    }
}
