import Foundation

public enum ElapsedFormat {
    /// 시작 시각부터 `now`까지의 경과. 시작을 모르면 "—".
    public static func string(since start: Date?, now: Date = Date()) -> String {
        guard let start else { return "—" }
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 { return "\(minutes)m" }
        return "\(seconds)s"
    }
}

public enum StatusFormat {
    public static func menuTitle(percent: Int, cpu: Double?, showCPU: Bool) -> String {
        guard showCPU else { return "\(percent)" }
        let cpuText = cpu.map { String(Int($0.rounded())) } ?? "–"
        return "\(percent)\n\(cpuText)"
    }

    public static func tooltip(
        _ snapshot: HostSnapshot,
        previousMinute: HistorySample? = nil,
        recentFive: HistorySample? = nil
    ) -> String {
        var lines = [
            "Used \(ByteFormat.string(snapshot.usedBytes)) / \(ByteFormat.string(snapshot.totalBytes)) (\(snapshot.percent)%)",
            "Pressure \(snapshot.pressure.label)",
            "Swap \(ByteFormat.string(snapshot.swapUsedBytes)) / \(ByteFormat.string(snapshot.swapTotalBytes))",
            "CPU \(cpuText(snapshot.cpuPercent))"
        ]
        var trend: [String] = []
        if let previousMinute {
            let percent = MemoryMath.percent(used: previousMinute.usedBytes, total: previousMinute.totalBytes)
            trend.append("1 min ago \(percent)%")
        }
        if let recentFive {
            let percent = MemoryMath.percent(used: recentFive.usedBytes, total: recentFive.totalBytes)
            trend.append("Last 5 min \(percent)%")
        }
        if !trend.isEmpty {
            lines.append(trend.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    public static func text(_ snapshot: HostSnapshot) -> String {
        """
        Memory  \(ByteFormat.string(snapshot.usedBytes)) / \(ByteFormat.string(snapshot.totalBytes)) (\(snapshot.percent)%)
          App \(ByteFormat.string(snapshot.appBytes)) · Wired \(ByteFormat.string(snapshot.wiredBytes)) · Compressed \(ByteFormat.string(snapshot.compressedBytes))
        Pressure \(snapshot.pressure.label)
        Swap    \(ByteFormat.string(snapshot.swapUsedBytes)) / \(ByteFormat.string(snapshot.swapTotalBytes))
        CPU     \(cpuText(snapshot.cpuPercent))
        """
    }

    public static func json(
        _ snapshot: HostSnapshot,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        CLIJSON.success(command: "status", data: data(snapshot), toolVersion: toolVersion, now: now)
    }

    static func data(_ snapshot: HostSnapshot) -> [String: Any] {
        [
            "appBytes": snapshot.appBytes,
            "capturedAt": CLIJSON.iso(snapshot.capturedAt),
            "compressedBytes": snapshot.compressedBytes,
            "cpuPercent": CLIJSON.decimal(snapshot.cpuPercent),
            "percent": snapshot.percent,
            "pressure": snapshot.pressure.rawValue,
            "swapTotalBytes": snapshot.swapTotalBytes,
            "swapUsedBytes": snapshot.swapUsedBytes,
            "totalBytes": snapshot.totalBytes,
            "usedBytes": snapshot.usedBytes,
            "usedMetric": CLIJSON.usedMetric,
            "wiredBytes": snapshot.wiredBytes
        ]
    }

    private static func cpuText(_ cpu: Double?) -> String {
        guard let cpu else { return "—" }
        return "\(Int(cpu.rounded()))%"
    }
}

public struct HistoryWindow: Equatable, Sendable {
    public var storedCount: Int
    public var rows: [HistorySample]
    public var requestedCount: Int
    public var since: Date?
}

public enum HistoryFormat {
    /// `--since` narrows the buffer first. `--count` then keeps the newest rows. `0` keeps the window.
    public static func select(samples: [HistorySample], since: Date?, count: Int) -> HistoryWindow {
        let ordered = samples.sorted { $0.timestamp < $1.timestamp }
        let filtered: [HistorySample]
        if let since {
            filtered = ordered.filter { $0.timestamp >= since }
        } else {
            filtered = ordered
        }
        let rows = count == 0 ? filtered : Array(filtered.suffix(max(0, count)))
        return HistoryWindow(storedCount: samples.count, rows: rows, requestedCount: count, since: since)
    }

    public static func text(
        samples: [HistorySample],
        bucket: HistoryBucket,
        count: Int = CLIDefaults.historyCount,
        since: Date? = nil
    ) -> String {
        let title = bucket == .oneMinute ? "1-minute history" : "5-minute history"
        let window = select(samples: samples, since: since, count: count)
        guard window.storedCount > 0 else {
            return "\(title) 0 samples\nNo history yet. Samples appear here after the menu bar app records them."
        }
        var lines = ["\(title) \(window.storedCount) samples"]
        if window.rows.isEmpty {
            lines.append("No samples in that window.")
            return lines.joined(separator: "\n")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        for sample in window.rows {
            let percent = MemoryMath.percent(used: sample.usedBytes, total: sample.totalBytes)
            let cpu = sample.cpuPercent.map { "\(Int($0.rounded()))%" } ?? "—"
            lines.append(
                "\(formatter.string(from: sample.timestamp))  \(percent)%  \(ByteFormat.string(sample.usedBytes))/\(ByteFormat.string(sample.totalBytes))  Pressure \(sample.pressure.label)  Swap \(ByteFormat.string(sample.swapUsed))/\(ByteFormat.string(sample.swapTotal))  CPU \(cpu)"
            )
        }
        return lines.joined(separator: "\n")
    }

    public static func json(
        samples: [HistorySample],
        bucket: HistoryBucket,
        count: Int = CLIDefaults.historyCount,
        since: Date? = nil,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        let window = select(samples: samples, since: since, count: count)
        let rows: [[String: Any]] = window.rows.map { sample in
            [
                "cpuPercent": CLIJSON.decimal(sample.cpuPercent),
                "percent": MemoryMath.percent(used: sample.usedBytes, total: sample.totalBytes),
                "pressure": sample.pressure.rawValue,
                "swapTotalBytes": sample.swapTotal,
                "swapUsedBytes": sample.swapUsed,
                "timestamp": CLIJSON.iso(sample.timestamp),
                "totalBytes": sample.totalBytes,
                "usedBytes": sample.usedBytes
            ]
        }
        var data: [String: Any] = [
            "bucket": bucket == .oneMinute ? "1m" : "5m",
            "count": window.requestedCount,
            "memoryMetric": CLIJSON.usedMetric,
            "returnedCount": window.rows.count,
            "samples": rows,
            "storedCount": window.storedCount
        ]
        if let since {
            data["since"] = CLIJSON.iso(since)
        }
        return CLIJSON.success(command: "history", data: data, toolVersion: toolVersion, now: now)
    }
}

public enum PressureFormat {
    /// 1-minute samples cover the recent day. Older points in the window come from the 5-minute bucket.
    public static func samples(
        oneMinute: [HistorySample],
        fiveMinute: [HistorySample],
        since: Date
    ) -> [HistorySample] {
        let one = oneMinute.filter { $0.timestamp >= since }.sorted { $0.timestamp < $1.timestamp }
        let oldest = one.first?.timestamp
        let five = fiveMinute.filter { sample in
            guard sample.timestamp >= since else { return false }
            if let oldest { return sample.timestamp < oldest }
            return true
        }
        return (five + one).sorted { $0.timestamp < $1.timestamp }
    }

    public static func json(
        snapshot: HostSnapshot,
        samples: [HistorySample],
        since: Date?,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        CLIJSON.success(
            command: "pressure",
            data: data(snapshot: snapshot, samples: samples, since: since),
            toolVersion: toolVersion,
            now: now
        )
    }

    public static func text(snapshot: HostSnapshot, samples: [HistorySample], since: Date?) -> String {
        var lines = [
            "Pressure \(snapshot.pressure.label)",
            "Memory  \(ByteFormat.string(snapshot.usedBytes)) / \(ByteFormat.string(snapshot.totalBytes)) (\(snapshot.percent)%)",
            "Unused  \(ByteFormat.string(unused(snapshot)))",
            "  App \(ByteFormat.string(snapshot.appBytes)) · Wired \(ByteFormat.string(snapshot.wiredBytes)) · Compressed \(ByteFormat.string(snapshot.compressedBytes))",
            "Swap    \(ByteFormat.string(snapshot.swapUsedBytes)) / \(ByteFormat.string(snapshot.swapTotalBytes))"
        ]
        if let since {
            lines.append("Since   \(CLIJSON.iso(since))")
            if let peak = usedPeak(samples) {
                lines.append("Peak used \(ByteFormat.string(peak.sample.usedBytes)) at \(CLIJSON.iso(peak.sample.timestamp))")
            } else {
                lines.append("No history samples in that window.")
            }
            if let pressure = pressurePeak(samples) {
                lines.append("Peak pressure \(pressure.label)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func data(snapshot: HostSnapshot, samples: [HistorySample], since: Date?) -> [String: Any] {
        var data: [String: Any] = [
            "appBytes": snapshot.appBytes,
            "capturedAt": CLIJSON.iso(snapshot.capturedAt),
            "compressedBytes": snapshot.compressedBytes,
            "percent": snapshot.percent,
            "pressure": snapshot.pressure.rawValue,
            "swapTotalBytes": snapshot.swapTotalBytes,
            "swapUsedBytes": snapshot.swapUsedBytes,
            "totalBytes": snapshot.totalBytes,
            "unusedBytes": unused(snapshot),
            "usedBytes": snapshot.usedBytes,
            "usedMetric": CLIJSON.usedMetric,
            "wiredBytes": snapshot.wiredBytes
        ]
        guard let since else { return data }
        data["since"] = CLIJSON.iso(since)
        if let pressure = pressurePeak(samples) {
            data["pressurePeak"] = pressure.rawValue
        } else {
            data["pressurePeak"] = NSNull()
        }
        if let peak = usedPeak(samples) {
            data["usedPeak"] = peak.sample.usedBytes
            data["usedPeakAt"] = CLIJSON.iso(peak.sample.timestamp)
        } else {
            data["usedPeak"] = NSNull()
            data["usedPeakAt"] = NSNull()
        }
        return data
    }

    private static func unused(_ snapshot: HostSnapshot) -> UInt64 {
        snapshot.totalBytes >= snapshot.usedBytes ? snapshot.totalBytes - snapshot.usedBytes : 0
    }

    private static func pressurePeak(_ samples: [HistorySample]) -> MemoryPressure? {
        samples.max { $0.pressure.rank < $1.pressure.rank }?.pressure
    }

    private static func usedPeak(_ samples: [HistorySample]) -> (sample: HistorySample, index: Int)? {
        var best: (sample: HistorySample, index: Int)?
        for (index, sample) in samples.enumerated() {
            guard let current = best else {
                best = (sample, index)
                continue
            }
            if sample.usedBytes > current.sample.usedBytes
                || (sample.usedBytes == current.sample.usedBytes && sample.timestamp >= current.sample.timestamp) {
                best = (sample, index)
            }
        }
        return best
    }
}

public enum FindFormat {
    public static func result(
        groups: [ProcessGroup],
        query: String,
        count: Int,
        sort: TopSort,
        json: Bool,
        toolVersion: String = AppVersion.current,
        now: Date = Date(),
        since: Date? = nil,
        series: GroupSeriesLoad = .missing
    ) -> CLIResult {
        let found = matches(groups: groups, query: query, sort: sort, count: count)
        if found.isEmpty {
            let message = "No match for \(query)."
            if json {
                return CLIResult(
                    stdout: CLIJSON.failure(
                        command: "find",
                        code: CLIJSON.notFound,
                        message: message,
                        toolVersion: toolVersion,
                        now: now
                    ) + "\n",
                    stderr: "",
                    code: 1
                )
            }
            return CLIResult(stdout: "", stderr: message + "\n", code: 1)
        }
        if json {
            return CLIResult(
                stdout: jsonText(
                    query: query,
                    count: count,
                    sort: sort,
                    matches: found,
                    toolVersion: toolVersion,
                    now: now,
                    since: since,
                    series: series
                ) + "\n",
                stderr: "",
                code: 0
            )
        }
        return CLIResult(stdout: text(query: query, matches: found) + "\n", stderr: "", code: 0)
    }

    static func matches(groups: [ProcessGroup], query: String, sort: TopSort, count: Int) -> [Match] {
        let found = collect(groups: groups, query: query)
        let ranked = found.sorted { comesBefore($0, $1, sort: sort) }
        if count == 0 { return ranked }
        return Array(ranked.prefix(max(0, count)))
    }

    static func jsonText(
        query: String,
        count: Int,
        sort: TopSort,
        matches: [Match],
        toolVersion: String,
        now: Date,
        since: Date? = nil,
        series: GroupSeriesLoad = .missing
    ) -> String {
        let windowStart = since ?? now.addingTimeInterval(-3_600)
        let trendQuery = GroupCoverageQuery(
            missing: series.missing,
            corrupt: series.corrupt,
            oneMinuteEnabled: false,
            sinceMs: milliseconds(windowStart),
            nowMs: milliseconds(now)
        )
        let reported = GroupSeriesCodec.coverage(series: series.series, query: trendQuery)
        let data: [String: Any] = [
            "count": count,
            "coverage": coverageObject(reported),
            "matches": matches.map { row($0, query: trendQuery, series: series, since: windowStart) },
            "memoryMetric": CLIJSON.memoryMetric,
            "query": query,
            "sort": sort.rawValue
        ]
        return CLIJSON.success(command: "find", data: data, toolVersion: toolVersion, now: now)
    }

    private static func text(query: String, matches: [Match]) -> String {
        var lines = ["\(query)  \(matches.count) matches"]
        for match in matches {
            switch match {
            case .group(let group):
                let cpu = group.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—"
                lines.append("group  \(group.name)  \(ByteFormat.string(group.footprint))  \(cpu)")
            case .process(let member, let group):
                let memory = member.footprint.map(ByteFormat.string) ?? "Unreadable"
                let cpu = member.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—"
                lines.append("pid \(member.pid)  \(member.name)  \(group.name)  \(memory)  \(cpu)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func row(
        _ match: Match,
        query: GroupCoverageQuery,
        series: GroupSeriesLoad,
        since: Date
    ) -> [String: Any] {
        switch match {
        case .group(let group):
            let started = group.members.compactMap(\.startedAt).min()
            let trend = GroupSeriesCodec.trend(series: series.series, id: group.id, query: query)
            return [
                "cpuPercent": CLIJSON.decimal(group.cpuPercent),
                "groupName": group.name,
                "id": group.id,
                "kind": "group",
                "memoryBytes": group.footprint,
                "name": group.name,
                "startedAt": started.map { CLIJSON.iso($0) } ?? NSNull(),
                "trend": trendObject(trend, since: since),
                "trendAvailable": trend.available
            ]
        case .process(let member, let group):
            let trend = GroupSeriesCodec.trend(series: series.series, id: "pid:\(member.pid)", query: query)
            return [
                "cpuPercent": CLIJSON.decimal(member.cpuPercent),
                "groupName": group.name,
                "id": "pid:\(member.pid)",
                "kind": "process",
                "memoryBytes": CLIJSON.bytes(member.footprint),
                "name": member.name,
                "pid": Int(member.pid),
                "startedAt": member.startedAt.map { CLIJSON.iso($0) } ?? NSNull(),
                "trend": trendObject(trend, since: since),
                "trendAvailable": trend.available
            ]
        }
    }

    static func coverageObject(_ coverage: GroupCoverage) -> [String: Any] {
        [
            "from": coverage.fromMs.map { CLIJSON.iso(Date(timeIntervalSince1970: Double($0) / 1000)) } ?? NSNull(),
            "reason": coverage.reason ?? NSNull(),
            "resolution": coverage.resolution,
            "sampleCount": coverage.sampleCount,
            "status": coverage.status,
            "to": coverage.toMs.map { CLIJSON.iso(Date(timeIntervalSince1970: Double($0) / 1000)) } ?? NSNull()
        ]
    }

    static func coverageObject(_ coverage: GroupCoverage, note: String?) -> [String: Any] {
        var object = coverageObject(coverage)
        object["note"] = note ?? NSNull()
        return object
    }

    private static func trendObject(_ trend: GroupTrend, since: Date) -> Any {
        guard trend.available else { return NSNull() }
        let points: [[String: Any]] = trend.points.map { point in
            let cpu = point.cpuValid ? Double(point.cpuCenti) / 100 : nil
            return [
                "cpuPercent": CLIJSON.decimal(cpu),
                "memoryBytes": point.memoryBytes,
                "timestamp": CLIJSON.iso(Date(timeIntervalSince1970: Double(point.timestampMs) / 1000))
            ]
        }
        return [
            "points": points,
            "since": CLIJSON.iso(since)
        ]
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static func collect(groups: [ProcessGroup], query: String) -> [Match] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        if needle.allSatisfy(isASCIIDigit), let pid = Int32(needle) {
            var items: [Match] = []
            for group in groups {
                let member = group.members.first { $0.pid == pid }
                guard group.pids.contains(pid) || member != nil else { continue }
                items.append(.group(group))
                if let member { items.append(.process(member, group: group)) }
            }
            return items
        }
        var items: [Match] = []
        for group in groups {
            if matchesName(group.name, needle: needle) {
                items.append(.group(group))
            }
            for member in group.members where matchesMember(member, needle: needle) {
                items.append(.process(member, group: group))
            }
        }
        return items
    }

    private static func comesBefore(_ lhs: Match, _ rhs: Match, sort: TopSort) -> Bool {
        switch sort {
        case .memory:
            let left = memory(lhs) ?? 0
            let right = memory(rhs) ?? 0
            if left != right { return left > right }
        case .cpu:
            let left = cpu(lhs) ?? -1
            let right = cpu(rhs) ?? -1
            if left != right { return left > right }
        }
        if name(lhs) != name(rhs) { return name(lhs) < name(rhs) }
        return pid(lhs) < pid(rhs)
    }

    private static func memory(_ match: Match) -> UInt64? {
        switch match {
        case .group(let group): return group.footprint
        case .process(let member, _): return member.footprint
        }
    }

    private static func cpu(_ match: Match) -> Double? {
        switch match {
        case .group(let group): return group.cpuPercent
        case .process(let member, _): return member.cpuPercent
        }
    }

    private static func name(_ match: Match) -> String {
        switch match {
        case .group(let group): return group.name
        case .process(let member, _): return member.name
        }
    }

    private static func pid(_ match: Match) -> Int32 {
        switch match {
        case .group: return 0
        case .process(let member, _): return member.pid
        }
    }

    private static func matchesName(_ name: String, needle: String) -> Bool {
        name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func matchesMember(_ member: GroupMember, needle: String) -> Bool {
        if matchesName(member.name, needle: needle) { return true }
        let executable = URL(fileURLWithPath: member.path).lastPathComponent
        if !executable.isEmpty, matchesName(executable, needle: needle) { return true }
        if let subtitle = member.subtitle, !subtitle.isEmpty, matchesName(subtitle, needle: needle) { return true }
        return false
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    enum Match {
        case group(ProcessGroup)
        case process(GroupMember, group: ProcessGroup)
    }
}
