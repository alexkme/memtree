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

public enum TreemapPaging {
    public static let pageSize = 20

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

    public static func page(items: [TreemapItem], offset: Int) -> [TreemapItem] {
        let ranked = items.filter { !$0.isOther && $0.value > 0 }.sorted { $0.value > $1.value }
        guard offset >= 0, offset < ranked.count else { return [] }
        let end = min(offset + pageSize, ranked.count)
        var visible = Array(ranked[offset..<end])
        if end < ranked.count {
            let rest = ranked[end...]
            visible.append(
                TreemapItem(
                    id: "other",
                    name: "기타",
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

    public static func breadcrumbs(offset: Int) -> [(title: String, offset: Int)] {
        var crumbs = [(title: "전체", offset: 0)]
        var cursor = pageSize
        let clamped = max(0, offset)
        while cursor <= clamped {
            crumbs.append((title: "\(cursor + 1)–\(cursor + pageSize)위", offset: cursor))
            cursor += pageSize
        }
        return crumbs
    }
}

public enum TopFormat {
    public static func text(groups: [ProcessGroup], sort: TopSort) -> String {
        let ranked = ordered(groups, sort: sort)
        let items = TreemapPaging.items(groups: ranked, mode: sort == .cpu ? .cpu : .memory)
        let page = TreemapPaging.page(items: items, offset: 0)
        guard !page.isEmpty else { return "표시할 프로세스가 없습니다.\n" }
        var lines = ["순위  이름  값  전체 대비  프로세스"]
        let total = items.reduce(0) { $0 + $1.value }
        for (index, item) in page.enumerated() {
            let share = total > 0 ? item.value / total * 100 : 0
            let value = sort == .cpu
                ? String(format: "%.1f%%", item.value)
                : ByteFormat.string(UInt64(item.value))
            let rank = item.isOther ? "기타" : "\(index + 1)"
            lines.append("\(rank)  \(item.name)  \(value)  \(Int(share.rounded()))%  \(item.childCount)")
        }
        let unreadable = groups.reduce(0) { $0 + $1.unreadableCount }
        if unreadable > 0 {
            lines.append("권한 없음 \(unreadable)개 프로세스는 값 0으로 계산했습니다.")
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
