import Foundation

public struct TreemapSearchHit: Equatable, Sendable {
    public var groupID: String
    public var title: String
    public var subtitle: String
    public var valueText: String
    public var memberPID: Int32?

    public init(groupID: String, title: String, subtitle: String, valueText: String, memberPID: Int32?) {
        self.groupID = groupID
        self.title = title
        self.subtitle = subtitle
        self.valueText = valueText
        self.memberPID = memberPID
    }
}

public enum TreemapSearch {
    public static let resultLimit = 8

    /// 그룹 이름을 같은 이름의 프로세스보다 앞에 둔다. 표시 값은 선형이고, 면적 압축은 쓰지 않는다.
    public static func hits(
        matching text: String,
        groups: [ProcessGroup],
        mode: TreemapMode,
        limit: Int = TreemapSearch.resultLimit
    ) -> [TreemapSearchHit] {
        let query = fold(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty, limit > 0 else { return [] }

        var ranked: [(score: Int, value: Double, hit: TreemapSearchHit)] = []
        for group in groups {
            let groupMatched = matchScore(tokens: tokens, query: query, name: group.name, extra: "") != nil
            if let score = matchScore(tokens: tokens, query: query, name: group.name, extra: "") {
                ranked.append((
                    score,
                    sortValue(bytes: group.footprint, cpu: group.cpuPercent, mode: mode),
                    TreemapSearchHit(
                        groupID: group.id,
                        title: group.name,
                        subtitle: "\(group.childCount) processes",
                        valueText: valueText(bytes: group.footprint, cpu: group.cpuPercent, mode: mode),
                        memberPID: nil
                    )
                ))
            }
            let groupName = fold(group.name)
            for member in group.members {
                if groupMatched, fold(member.name) == groupName { continue }
                var parts = [member.path, String(member.pid)]
                if let subtitle = member.subtitle, !subtitle.isEmpty { parts.append(subtitle) }
                parts.append(contentsOf: member.arguments ?? [])
                let extra = parts.joined(separator: " ")
                guard let score = matchScore(tokens: tokens, query: query, name: member.name, extra: extra) else { continue }
                ranked.append((
                    score + 3,
                    sortValue(bytes: member.footprint, cpu: member.cpuPercent, mode: mode),
                    TreemapSearchHit(
                        groupID: group.id,
                        title: member.name,
                        subtitle: "\(group.name) · PID \(member.pid)",
                        valueText: valueText(bytes: member.footprint, cpu: member.cpuPercent, mode: mode),
                        memberPID: member.pid
                    )
                ))
            }
        }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.hit.title.localizedStandardCompare(rhs.hit.title) == .orderedAscending
        }
        return ranked.prefix(limit).map(\.hit)
    }

    private static func matchScore(tokens: [String], query: String, name: String, extra: String) -> Int? {
        let nameFold = fold(name)
        let extraFold = fold(extra)
        let haystack = extraFold.isEmpty ? nameFold : "\(nameFold) \(extraFold)"
        guard tokens.allSatisfy({ haystack.contains($0) }) else { return nil }
        if nameFold.hasPrefix(query) { return 0 }
        if nameFold.contains(query) { return 1 }
        if tokens.allSatisfy({ nameFold.contains($0) }) { return 2 }
        return 4
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func sortValue(bytes: UInt64?, cpu: Double?, mode: TreemapMode) -> Double {
        switch mode {
        case .memory:
            return Double(bytes ?? 0)
        case .cpu:
            return cpu ?? 0
        }
    }

    private static func valueText(bytes: UInt64?, cpu: Double?, mode: TreemapMode) -> String {
        switch mode {
        case .memory:
            guard let bytes else { return "–" }
            return ByteFormat.string(bytes)
        case .cpu:
            guard let cpu else { return "–" }
            return String(format: "%.1f%%", cpu)
        }
    }
}
