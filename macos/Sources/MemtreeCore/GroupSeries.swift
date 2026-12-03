import Foundation

/// Packed `groups.bin` (`MGP1`). The menu bar app keeps one packed buffer.
/// Byte layout, selection, and coverage: `docs/group-series.md`.
public struct GroupObservation: Equatable, Sendable {
    public var id: String
    public var name: String
    public var memoryBytes: UInt64
    public var cpuPercent: Double?

    public init(id: String, name: String, memoryBytes: UInt64, cpuPercent: Double?) {
        self.id = id
        self.name = name
        self.memoryBytes = memoryBytes
        self.cpuPercent = cpuPercent
    }

    public init(group: ProcessGroup) {
        self.init(id: group.id, name: group.name, memoryBytes: group.footprint, cpuPercent: group.cpuPercent)
    }
}

public struct GroupSelectConfig: Equatable, Sendable {
    public var k: Int
    public var kMax: Int
    public var cpuUnion: Int
    public var memoryFloor: UInt64
    public var cpuFloor: Double

    public init(k: Int, kMax: Int, cpuUnion: Int, memoryFloor: UInt64, cpuFloor: Double) {
        self.k = k
        self.kMax = kMax
        self.cpuUnion = cpuUnion
        self.memoryFloor = memoryFloor
        self.cpuFloor = cpuFloor
    }

    /// Ladder start from the plan. Measurement moved the operating point to `operating`.
    public static let initial = GroupSelectConfig(
        k: 30,
        kMax: 40,
        cpuUnion: 10,
        memoryFloor: UInt64(16) << 20,
        cpuFloor: 3.0
    )

    /// M4 collection settings. Five-minute samples, no CPU-union, 32 MiB floor.
    public static let operating = GroupSelectConfig(
        k: 20,
        kMax: 25,
        cpuUnion: 0,
        memoryFloor: UInt64(32) << 20,
        cpuFloor: 3.0
    )
}

public struct GroupEntry: Equatable, Sendable {
    public var idIndex: Int
    public var memoryBytes: UInt64
    public var cpuCenti: Int
    public var cpuValid: Bool

    public init(idIndex: Int, memoryBytes: UInt64, cpuCenti: Int, cpuValid: Bool) {
        self.idIndex = idIndex
        self.memoryBytes = memoryBytes
        self.cpuCenti = cpuCenti
        self.cpuValid = cpuValid
    }
}

public struct GroupSample: Equatable, Sendable {
    public var timestampMs: Int64
    public var entries: [GroupEntry]

    public init(timestampMs: Int64, entries: [GroupEntry]) {
        self.timestampMs = timestampMs
        self.entries = entries
    }
}

public struct GroupSeries: Equatable, Sendable {
    public var ids: [String]
    public var names: [String]
    public var oneMinute: [GroupSample]
    public var fiveMinute: [GroupSample]

    public init(
        ids: [String] = [],
        names: [String] = [],
        oneMinute: [GroupSample] = [],
        fiveMinute: [GroupSample] = []
    ) {
        self.ids = ids
        self.names = names
        self.oneMinute = oneMinute
        self.fiveMinute = fiveMinute
    }
}

public struct GroupRetention: Equatable, Sendable {
    public var oneCapacity: Int
    public var fiveCapacity: Int
    public var oneWindowMs: Int64
    public var fiveWindowMs: Int64

    public init(oneCapacity: Int, fiveCapacity: Int, oneWindowMs: Int64, fiveWindowMs: Int64) {
        self.oneCapacity = oneCapacity
        self.fiveCapacity = fiveCapacity
        self.oneWindowMs = oneWindowMs
        self.fiveWindowMs = fiveWindowMs
    }

    public static let initial = GroupRetention(
        oneCapacity: GroupSeriesCodec.oneMinuteCapacity,
        fiveCapacity: GroupSeriesCodec.fiveMinuteCapacity,
        oneWindowMs: GroupSeriesCodec.dayMs,
        fiveWindowMs: GroupSeriesCodec.weekMs
    )

    /// No 1-minute bucket. 2,016 five-minute samples (7 days).
    public static let operating = GroupRetention(
        oneCapacity: 0,
        fiveCapacity: GroupSeriesCodec.fiveMinuteCapacity,
        oneWindowMs: 0,
        fiveWindowMs: GroupSeriesCodec.weekMs
    )
}

public struct GroupCoverage: Equatable, Sendable {
    public var status: String
    public var resolution: String
    public var sampleCount: Int
    public var fromMs: Int64?
    public var toMs: Int64?
    public var reason: String?

    public init(
        status: String,
        resolution: String,
        sampleCount: Int,
        fromMs: Int64?,
        toMs: Int64?,
        reason: String?
    ) {
        self.status = status
        self.resolution = resolution
        self.sampleCount = sampleCount
        self.fromMs = fromMs
        self.toMs = toMs
        self.reason = reason
    }
}

public struct GroupTrendPoint: Equatable, Sendable {
    public var timestampMs: Int64
    public var memoryBytes: UInt64
    public var cpuCenti: Int
    public var cpuValid: Bool

    public init(timestampMs: Int64, memoryBytes: UInt64, cpuCenti: Int, cpuValid: Bool) {
        self.timestampMs = timestampMs
        self.memoryBytes = memoryBytes
        self.cpuCenti = cpuCenti
        self.cpuValid = cpuValid
    }
}

public struct GroupFileInfo: Equatable, Sendable {
    public var lastFiveMs: Int64?

    public init(lastFiveMs: Int64?) {
        self.lastFiveMs = lastFiveMs
    }
}

public struct GroupTrend: Equatable, Sendable {
    public var available: Bool
    public var points: [GroupTrendPoint]

    public init(available: Bool, points: [GroupTrendPoint]) {
        self.available = available
        self.points = points
    }
}

public struct GroupCoverageQuery: Equatable, Sendable {
    public var missing: Bool
    public var corrupt: Bool
    public var oneMinuteEnabled: Bool
    public var sinceMs: Int64
    public var nowMs: Int64

    public init(
        missing: Bool = false,
        corrupt: Bool = false,
        oneMinuteEnabled: Bool = true,
        sinceMs: Int64,
        nowMs: Int64
    ) {
        self.missing = missing
        self.corrupt = corrupt
        self.oneMinuteEnabled = oneMinuteEnabled
        self.sinceMs = sinceMs
        self.nowMs = nowMs
    }
}

/// Host-history gap rules for the five one-minute samples that become one five-minute sample.
public struct GroupSeriesFold: Sendable {
    public private(set) var pending: [GroupSample] = []
    private var lastMs: Int64?

    public init() {}

    public mutating func reset() {
        pending.removeAll()
        lastMs = nil
    }

    public mutating func push(_ minute: GroupSample) -> GroupSample? {
        guard minute.timestampMs > 0 else { return nil }
        if let lastMs {
            let gap = minute.timestampMs - lastMs
            if gap < GroupSeriesCodec.minIntervalMs { return nil }
            if gap > GroupSeriesCodec.gapMs { pending.removeAll() }
        }
        lastMs = minute.timestampMs
        pending.append(minute)
        guard pending.count >= 5 else { return nil }
        let rolled = GroupSeriesCodec.rollupFive(pending)
        pending.removeAll()
        return rolled
    }
}

public enum GroupSeriesCodec {
    public static let version = 1
    public static let headerBytes = 16
    public static let entryBytes = 13
    public static let sampleHeaderBytes = 10
    public static let cpuValidFlag: UInt8 = 0x01
    public static let maxEntriesPerSample = 1024
    public static let maxFileBytes = 16 * 1024 * 1024
    public static let oneMinuteCapacity = 1440
    public static let fiveMinuteCapacity = 2016
    public static let minuteMs: Int64 = 60_000
    public static let fiveMs: Int64 = 300_000
    public static let dayMs: Int64 = 86_400_000
    public static let weekMs: Int64 = 604_800_000
    public static let futureSlackMs: Int64 = 300_000
    public static let minIntervalMs: Int64 = 45_000
    public static let gapMs: Int64 = 90_000
    public static let minAverageHits = 2
    /// Full macOS `history.bin` (MTR1, 44 bytes per sample). Larger than Windows MTW2.
    public static let hostHistoryFullBytes = 12 + (1440 + 2016) * 44

    public static func select(_ groups: [GroupObservation], config raw: GroupSelectConfig) -> [GroupObservation] {
        let config = normalized(raw)
        var byID: [String: GroupObservation] = [:]
        for group in groups where !group.id.isEmpty {
            byID[group.id] = group
        }
        var candidates: [GroupObservation] = []
        var cpuPool: [GroupObservation] = []
        candidates.reserveCapacity(byID.count)
        for group in byID.values {
            let percent = knownCPU(group.cpuPercent)
            let memoryHit = group.memoryBytes >= config.memoryFloor
            let cpuHit = percent.map { $0 >= config.cpuFloor } ?? false
            guard memoryHit || cpuHit else { continue }
            var copy = group
            copy.cpuPercent = percent
            candidates.append(copy)
            if cpuHit, let percent {
                var ranked = copy
                ranked.cpuPercent = percent
                cpuPool.append(ranked)
            }
        }
        candidates.sort(by: memoryBefore)
        cpuPool.sort(by: cpuBefore)
        var picked: [GroupObservation] = []
        let memoryCount = min(config.k, candidates.count)
        picked.append(contentsOf: candidates.prefix(memoryCount))
        let cpuCount = min(config.cpuUnion, cpuPool.count)
        for extra in cpuPool.prefix(cpuCount) {
            if picked.count >= config.kMax { break }
            if !picked.contains(where: { $0.id == extra.id }) {
                picked.append(extra)
            }
        }
        return picked
    }

    public static func encode(_ series: GroupSeries) -> Data? {
        guard series.ids.count == series.names.count, series.ids.count <= 65_535 else { return nil }
        guard series.oneMinute.count <= 65_535, series.fiveMinute.count <= 65_535 else { return nil }
        var table: [UInt8] = []
        for index in series.ids.indices {
            let id = Array(series.ids[index].utf8)
            let name = Array(series.names[index].utf8)
            if id.isEmpty || id.count > 65_535 || name.count > 65_535 { return nil }
            appendU16(id.count, to: &table)
            table.append(contentsOf: id)
            appendU16(name.count, to: &table)
            table.append(contentsOf: name)
        }
        var bytes: [UInt8] = []
        let estimate = headerBytes + table.count
            + (series.oneMinute.count + series.fiveMinute.count) * (sampleHeaderBytes + 8 * entryBytes)
        bytes.reserveCapacity(max(estimate, headerBytes))
        bytes.append(contentsOf: [0x4d, 0x47, 0x50, 0x31])
        appendU16(version, to: &bytes)
        appendU16(0, to: &bytes)
        appendU16(series.oneMinute.count, to: &bytes)
        appendU16(series.fiveMinute.count, to: &bytes)
        appendU32(table.count, to: &bytes)
        bytes.append(contentsOf: table)
        for sample in series.oneMinute {
            guard appendSample(sample, idCount: series.ids.count, to: &bytes) else { return nil }
        }
        for sample in series.fiveMinute {
            guard appendSample(sample, idCount: series.ids.count, to: &bytes) else { return nil }
        }
        guard bytes.count <= maxFileBytes else { return nil }
        return Data(bytes)
    }

    public static func decode(_ data: Data) -> GroupSeries? {
        let bytes = [UInt8](data)
        guard bytes.count >= headerBytes, bytes.count <= maxFileBytes else { return nil }
        guard bytes[0] == 0x4d, bytes[1] == 0x47, bytes[2] == 0x50, bytes[3] == 0x31 else { return nil }
        guard readU16(bytes, 4) == version else { return nil }
        let oneCount = readU16(bytes, 8)
        let fiveCount = readU16(bytes, 10)
        let tableBytes = Int(readU32(bytes, 12))
        var offset = headerBytes
        guard tableBytes >= 0, offset + tableBytes <= bytes.count else { return nil }
        let tableEnd = offset + tableBytes
        var series = GroupSeries()
        while offset < tableEnd {
            guard offset + 2 <= tableEnd else { return nil }
            let idLength = Int(readU16(bytes, offset))
            offset += 2
            guard idLength > 0, offset + idLength + 2 <= tableEnd else { return nil }
            guard let id = String(bytes: bytes[offset..<(offset + idLength)], encoding: .utf8) else { return nil }
            offset += idLength
            let nameLength = Int(readU16(bytes, offset))
            offset += 2
            guard offset + nameLength <= tableEnd else { return nil }
            guard let name = String(bytes: bytes[offset..<(offset + nameLength)], encoding: .utf8) else { return nil }
            offset += nameLength
            series.ids.append(id)
            series.names.append(name)
        }
        guard offset == tableEnd, series.ids.count <= 65_535 else { return nil }
        series.oneMinute.reserveCapacity(oneCount)
        series.fiveMinute.reserveCapacity(fiveCount)
        for _ in 0..<oneCount {
            guard let sample = readSample(bytes, &offset, idCount: series.ids.count) else { return nil }
            series.oneMinute.append(sample)
        }
        for _ in 0..<fiveCount {
            guard let sample = readSample(bytes, &offset, idCount: series.ids.count) else { return nil }
            series.fiveMinute.append(sample)
        }
        guard offset == bytes.count else { return nil }
        return series
    }

    public static func rollupFive(_ minutes: [GroupSample]) -> GroupSample {
        guard let last = minutes.last else { return GroupSample(timestampMs: 0, entries: []) }
        struct Total {
            var hits = 0
            var memory: UInt64 = 0
            var cpu: Double = 0
            var cpuHits = 0
        }
        var totals: [Int: Total] = [:]
        for sample in minutes {
            var lastEntry: [Int: GroupEntry] = [:]
            for entry in sample.entries {
                lastEntry[entry.idIndex] = entry
            }
            for (id, entry) in lastEntry {
                var total = totals[id] ?? Total()
                total.hits += 1
                if total.memory > UInt64.max - entry.memoryBytes {
                    total.memory = UInt64.max
                } else {
                    total.memory += entry.memoryBytes
                }
                if entry.cpuValid {
                    total.cpu += Double(entry.cpuCenti)
                    total.cpuHits += 1
                }
                totals[id] = total
            }
        }
        var entries: [GroupEntry] = []
        for id in totals.keys.sorted() {
            guard let total = totals[id], total.hits >= minAverageHits else { continue }
            var entry = GroupEntry(
                idIndex: id,
                memoryBytes: total.memory / UInt64(total.hits),
                cpuCenti: 0,
                cpuValid: false
            )
            if total.cpuHits > 0 {
                let mean = total.cpu / Double(total.cpuHits)
                let rounded = Int(mean.rounded())
                entry.cpuCenti = min(max(rounded, 0), 65_535)
                entry.cpuValid = true
            }
            entries.append(entry)
        }
        return GroupSample(timestampMs: last.timestampMs, entries: entries)
    }

    public static func trim(_ series: inout GroupSeries, nowMs: Int64, retention: GroupRetention) {
        series.oneMinute = keep(
            series.oneMinute,
            nowMs: nowMs,
            windowMs: retention.oneWindowMs,
            capacity: retention.oneCapacity
        )
        series.fiveMinute = keep(
            series.fiveMinute,
            nowMs: nowMs,
            windowMs: retention.fiveWindowMs,
            capacity: retention.fiveCapacity
        )
    }

    /// Valid file, or nil when the bytes are not MGP1. Does not build per-entry objects.
    public static func inspect(_ data: Data) -> GroupFileInfo? {
        guard let parsed = parsePack([UInt8](data)) else { return nil }
        return GroupFileInfo(lastFiveMs: parsed.five.last?.stamp)
    }

    /// Appends one operating-point sample by copying kept sample bytes.
    /// A buffer that does not parse is replaced with a fresh file.
    public static func operatingPacked(appending observations: [GroupObservation], at nowMs: Int64, to packed: Data) -> Data? {
        guard nowMs > 0 else { return nil }
        let bytes = [UInt8](packed)
        var ids: [String] = []
        var names: [String] = []
        var spans: [PackSpan] = []
        if let parsed = bytes.isEmpty ? nil : parsePack(bytes) {
            ids = parsed.ids
            names = parsed.names
            spans = parsed.five
        }
        let retention = GroupRetention.operating
        var kept: [PackSpan] = []
        kept.reserveCapacity(spans.count)
        for span in spans {
            if span.stamp <= 0 || span.stamp > nowMs + futureSlackMs { continue }
            if span.stamp + retention.fiveWindowMs < nowMs { continue }
            kept.append(span)
        }
        var entries: [GroupEntry] = []
        for group in select(observations, config: .operating) {
            guard let index = internPacked(group, ids: &ids, names: &names) else { return nil }
            let cpu = centi(group.cpuPercent)
            entries.append(GroupEntry(
                idIndex: index,
                memoryBytes: group.memoryBytes,
                cpuCenti: cpu.value,
                cpuValid: cpu.valid
            ))
        }
        if kept.count + 1 > retention.fiveCapacity {
            kept.removeFirst(kept.count + 1 - retention.fiveCapacity)
        }
        var table: [UInt8] = []
        for index in ids.indices {
            let id = Array(ids[index].utf8)
            let name = Array(names[index].utf8)
            if id.isEmpty || id.count > 65_535 || name.count > 65_535 { return nil }
            appendU16(id.count, to: &table)
            table.append(contentsOf: id)
            appendU16(name.count, to: &table)
            table.append(contentsOf: name)
        }
        var samples: [UInt8] = []
        samples.reserveCapacity(kept.count * sampleHeaderBytes + sampleHeaderBytes + entries.count * entryBytes)
        for span in kept {
            samples.append(contentsOf: bytes[span.start..<span.end])
        }
        guard appendSample(GroupSample(timestampMs: nowMs, entries: entries), idCount: ids.count, to: &samples) else {
            return nil
        }
        guard table.count <= Int(UInt32.max), headerBytes + table.count + samples.count <= maxFileBytes else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(headerBytes + table.count + samples.count)
        out.append(contentsOf: [0x4d, 0x47, 0x50, 0x31])
        appendU16(version, to: &out)
        appendU16(0, to: &out)
        appendU16(0, to: &out)
        appendU16(kept.count + 1, to: &out)
        appendU32(table.count, to: &out)
        out.append(contentsOf: table)
        out.append(contentsOf: samples)
        return Data(out)
    }

    /// Operating point. Appends the current selection as one 5-minute sample.
    public static func appendOperatingSample(
        _ observations: [GroupObservation],
        at nowMs: Int64,
        into series: inout GroupSeries
    ) {
        guard nowMs > 0 else { return }
        var entries: [GroupEntry] = []
        for group in select(observations, config: .operating) {
            let index = intern(group, into: &series)
            let cpu = centi(group.cpuPercent)
            entries.append(GroupEntry(
                idIndex: index,
                memoryBytes: group.memoryBytes,
                cpuCenti: cpu.value,
                cpuValid: cpu.valid
            ))
        }
        series.fiveMinute.append(GroupSample(timestampMs: nowMs, entries: entries))
        trim(&series, nowMs: nowMs, retention: .operating)
    }

    /// `none` or reason `short` is unavailable. An unknown id is unavailable.
    /// A partial series with a gap still returns the points that exist.
    public static func trend(series: GroupSeries?, id: String, query: GroupCoverageQuery) -> GroupTrend {
        let reported = coverage(series: series, query: query)
        if reported.status == "none" || reported.reason == "short" {
            return GroupTrend(available: false, points: [])
        }
        guard let series, !query.missing, !query.corrupt, let idIndex = series.ids.firstIndex(of: id) else {
            return GroupTrend(available: false, points: [])
        }
        let horizon = query.nowMs + futureSlackMs
        let samples = usesFive(series: series, query: query, horizon: horizon) ? series.fiveMinute : series.oneMinute
        var points: [GroupTrendPoint] = []
        for sample in samples {
            guard sample.timestampMs > 0, sample.timestampMs >= query.sinceMs, sample.timestampMs <= horizon else { continue }
            guard let entry = sample.entries.last(where: { $0.idIndex == idIndex }) else { continue }
            points.append(GroupTrendPoint(
                timestampMs: sample.timestampMs,
                memoryBytes: entry.memoryBytes,
                cpuCenti: entry.cpuValid ? entry.cpuCenti : 0,
                cpuValid: entry.cpuValid
            ))
        }
        points.sort { $0.timestampMs < $1.timestampMs }
        if points.isEmpty {
            return GroupTrend(available: false, points: [])
        }
        return GroupTrend(available: true, points: points)
    }

    public static func coverage(series: GroupSeries?, query: GroupCoverageQuery) -> GroupCoverage {
        let horizon = query.nowMs + futureSlackMs
        let usable = (query.corrupt || query.missing) ? nil : series
        let useFive = usesFive(series: series, query: query, horizon: horizon)
        let resolution = useFive ? "5m" : "1m"
        let bucket = useFive ? fiveMs : minuteMs
        if query.corrupt {
            return GroupCoverage(status: "none", resolution: resolution, sampleCount: 0, fromMs: nil, toMs: nil, reason: "corrupt")
        }
        guard let usable else {
            return GroupCoverage(status: "none", resolution: resolution, sampleCount: 0, fromMs: nil, toMs: nil, reason: "missing")
        }
        let chosen = useFive ? usable.fiveMinute : usable.oneMinute
        let stored = chosen
            .filter { $0.timestampMs > 0 && $0.timestampMs <= horizon }
            .sorted { $0.timestampMs < $1.timestampMs }
        let other = !usable.oneMinute.isEmpty || !usable.fiveMinute.isEmpty
        if stored.isEmpty {
            return GroupCoverage(
                status: other ? "partial" : "none",
                resolution: resolution,
                sampleCount: 0,
                fromMs: nil,
                toMs: nil,
                reason: other ? "short" : "missing"
            )
        }
        let windowed = stored.filter { $0.timestampMs >= query.sinceMs }
        if windowed.isEmpty || windowed[0].timestampMs > query.sinceMs + bucket
            || windowed[windowed.count - 1].timestampMs + 2 * bucket < query.nowMs {
            return GroupCoverage(
                status: "partial",
                resolution: resolution,
                sampleCount: windowed.count,
                fromMs: stored[0].timestampMs,
                toMs: stored[stored.count - 1].timestampMs,
                reason: "short"
            )
        }
        for index in 1..<windowed.count where windowed[index].timestampMs - windowed[index - 1].timestampMs > 2 * bucket {
            return GroupCoverage(
                status: "partial",
                resolution: resolution,
                sampleCount: windowed.count,
                fromMs: stored[0].timestampMs,
                toMs: stored[stored.count - 1].timestampMs,
                reason: "gap"
            )
        }
        return GroupCoverage(
            status: "full",
            resolution: resolution,
            sampleCount: windowed.count,
            fromMs: stored[0].timestampMs,
            toMs: stored[stored.count - 1].timestampMs,
            reason: nil
        )
    }

    private static func normalized(_ config: GroupSelectConfig) -> GroupSelectConfig {
        var copy = config
        if copy.k < 0 { copy.k = 0 }
        if copy.kMax < copy.k { copy.kMax = copy.k }
        if copy.cpuUnion < 0 { copy.cpuUnion = 0 }
        if !copy.cpuFloor.isFinite || copy.cpuFloor < 0 { copy.cpuFloor = 0 }
        return copy
    }

    private static func knownCPU(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func utf8Less(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    private static func memoryBefore(_ lhs: GroupObservation, _ rhs: GroupObservation) -> Bool {
        if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
        let left = knownCPU(lhs.cpuPercent)
        let right = knownCPU(rhs.cpuPercent)
        if (left == nil) != (right == nil) { return left != nil }
        if let left, let right, left != right { return left > right }
        return utf8Less(lhs.id, rhs.id)
    }

    private static func cpuBefore(_ lhs: GroupObservation, _ rhs: GroupObservation) -> Bool {
        let left = lhs.cpuPercent ?? -1
        let right = rhs.cpuPercent ?? -1
        if left != right { return left > right }
        if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
        return utf8Less(lhs.id, rhs.id)
    }

    private static func keep(_ samples: [GroupSample], nowMs: Int64, windowMs: Int64, capacity: Int) -> [GroupSample] {
        guard windowMs > 0, capacity > 0 else { return [] }
        var kept: [GroupSample] = []
        kept.reserveCapacity(samples.count)
        for sample in samples {
            if sample.timestampMs <= 0 || sample.timestampMs > nowMs + futureSlackMs { continue }
            if sample.timestampMs + windowMs < nowMs { continue }
            kept.append(sample)
        }
        if kept.count > capacity {
            kept.removeFirst(kept.count - capacity)
        }
        return kept
    }

    private static func usesFive(series: GroupSeries?, query: GroupCoverageQuery, horizon: Int64) -> Bool {
        let longWindow = query.nowMs > query.sinceMs && query.nowMs - query.sinceMs > dayMs
        let usable = (query.corrupt || query.missing) ? nil : series
        let oneInWindow = count(in: usable?.oneMinute ?? [], sinceMs: query.sinceMs, horizonMs: horizon)
        let fiveInWindow = count(in: usable?.fiveMinute ?? [], sinceMs: query.sinceMs, horizonMs: horizon)
        return !query.oneMinuteEnabled || longWindow || (oneInWindow == 0 && fiveInWindow > 0)
    }

    private struct PackSpan {
        var start: Int
        var end: Int
        var stamp: Int64
    }

    private struct ParsedPack {
        var ids: [String]
        var names: [String]
        var five: [PackSpan]
    }

    /// Walks the file and checks entry indices without retaining them.
    private static func parsePack(_ bytes: [UInt8]) -> ParsedPack? {
        guard bytes.count >= headerBytes, bytes.count <= maxFileBytes else { return nil }
        guard bytes[0] == 0x4d, bytes[1] == 0x47, bytes[2] == 0x50, bytes[3] == 0x31 else { return nil }
        guard readU16(bytes, 4) == version else { return nil }
        let oneCount = readU16(bytes, 8)
        let fiveCount = readU16(bytes, 10)
        let tableBytes = Int(readU32(bytes, 12))
        var offset = headerBytes
        guard offset + tableBytes <= bytes.count else { return nil }
        let tableEnd = offset + tableBytes
        var parsed = ParsedPack(ids: [], names: [], five: [])
        parsed.ids.reserveCapacity(64)
        while offset < tableEnd {
            guard offset + 2 <= tableEnd else { return nil }
            let idLength = readU16(bytes, offset)
            offset += 2
            guard idLength > 0, offset + idLength + 2 <= tableEnd else { return nil }
            guard let id = String(bytes: bytes[offset..<(offset + idLength)], encoding: .utf8) else { return nil }
            offset += idLength
            let nameLength = readU16(bytes, offset)
            offset += 2
            guard offset + nameLength <= tableEnd else { return nil }
            guard let name = String(bytes: bytes[offset..<(offset + nameLength)], encoding: .utf8) else { return nil }
            offset += nameLength
            parsed.ids.append(id)
            parsed.names.append(name)
        }
        guard offset == tableEnd, parsed.ids.count <= 65_535 else { return nil }
        var seen = [Bool](repeating: false, count: parsed.ids.count)
        for _ in 0..<oneCount {
            guard skipSample(bytes, &offset, seen: &seen) != nil else { return nil }
        }
        parsed.five.reserveCapacity(fiveCount)
        for _ in 0..<fiveCount {
            let start = offset
            guard let stamp = skipSample(bytes, &offset, seen: &seen) else { return nil }
            parsed.five.append(PackSpan(start: start, end: offset, stamp: stamp))
        }
        guard offset == bytes.count else { return nil }
        return parsed
    }

    private static func skipSample(_ bytes: [UInt8], _ offset: inout Int, seen: inout [Bool]) -> Int64? {
        guard offset + sampleHeaderBytes <= bytes.count else { return nil }
        let stamp = readI64(bytes, offset)
        let count = readU16(bytes, offset + 8)
        offset += sampleHeaderBytes
        guard stamp > 0, count <= maxEntriesPerSample, offset + count * entryBytes <= bytes.count else { return nil }
        for index in seen.indices { seen[index] = false }
        for _ in 0..<count {
            let idIndex = readU16(bytes, offset)
            if idIndex >= seen.count || seen[idIndex] { return nil }
            seen[idIndex] = true
            offset += entryBytes
        }
        return stamp
    }

    private static func internPacked(_ group: GroupObservation, ids: inout [String], names: inout [String]) -> Int? {
        if let index = ids.firstIndex(of: group.id) {
            if !group.name.isEmpty {
                names[index] = group.name
            }
            return index
        }
        guard ids.count < 65_535 else { return nil }
        ids.append(group.id)
        names.append(group.name)
        return ids.count - 1
    }

    private static func intern(_ group: GroupObservation, into series: inout GroupSeries) -> Int {
        if let index = series.ids.firstIndex(of: group.id) {
            if !group.name.isEmpty {
                series.names[index] = group.name
            }
            return index
        }
        series.ids.append(group.id)
        series.names.append(group.name)
        return series.ids.count - 1
    }

    private static func centi(_ percent: Double?) -> (value: Int, valid: Bool) {
        guard let percent, percent.isFinite, percent >= 0 else { return (0, false) }
        let rounded = Int((percent * 100).rounded())
        return (min(max(rounded, 0), 65_535), true)
    }

    private static func count(in samples: [GroupSample], sinceMs: Int64, horizonMs: Int64) -> Int {
        samples.reduce(into: 0) { total, sample in
            if sample.timestampMs > 0 && sample.timestampMs >= sinceMs && sample.timestampMs <= horizonMs {
                total += 1
            }
        }
    }

    private static func appendSample(_ sample: GroupSample, idCount: Int, to bytes: inout [UInt8]) -> Bool {
        guard sample.timestampMs > 0, sample.entries.count <= maxEntriesPerSample else { return false }
        var seen = Set<Int>()
        appendI64(sample.timestampMs, to: &bytes)
        appendU16(sample.entries.count, to: &bytes)
        for entry in sample.entries {
            if entry.idIndex < 0 || entry.idIndex >= idCount || !seen.insert(entry.idIndex).inserted {
                return false
            }
            appendU16(entry.idIndex, to: &bytes)
            appendU64(entry.memoryBytes, to: &bytes)
            let centi = entry.cpuValid ? min(max(entry.cpuCenti, 0), 65_535) : 0
            appendU16(centi, to: &bytes)
            bytes.append(entry.cpuValid ? cpuValidFlag : 0)
        }
        return true
    }

    private static func readSample(_ bytes: [UInt8], _ offset: inout Int, idCount: Int) -> GroupSample? {
        guard offset + sampleHeaderBytes <= bytes.count else { return nil }
        let stamp = readI64(bytes, offset)
        let count = readU16(bytes, offset + 8)
        offset += sampleHeaderBytes
        guard stamp > 0, count <= maxEntriesPerSample else { return nil }
        guard offset + count * entryBytes <= bytes.count else { return nil }
        var entries: [GroupEntry] = []
        entries.reserveCapacity(count)
        var seen = Set<Int>()
        for _ in 0..<count {
            let idIndex = Int(readU16(bytes, offset))
            let memory = readU64(bytes, offset + 2)
            let centi = Int(readU16(bytes, offset + 10))
            let valid = (bytes[offset + 12] & cpuValidFlag) != 0
            if idIndex >= idCount || !seen.insert(idIndex).inserted { return nil }
            entries.append(GroupEntry(
                idIndex: idIndex,
                memoryBytes: memory,
                cpuCenti: valid ? centi : 0,
                cpuValid: valid
            ))
            offset += entryBytes
        }
        return GroupSample(timestampMs: stamp, entries: entries)
    }

    private static func appendU16(_ value: Int, to bytes: inout [UInt8]) {
        let unsigned = UInt16(truncatingIfNeeded: value)
        bytes.append(UInt8(unsigned & 0xff))
        bytes.append(UInt8((unsigned >> 8) & 0xff))
    }

    private static func appendU32(_ value: Int, to bytes: inout [UInt8]) {
        var remaining = UInt32(truncatingIfNeeded: value)
        for _ in 0..<4 {
            bytes.append(UInt8(remaining & 0xff))
            remaining >>= 8
        }
    }

    private static func appendU64(_ value: UInt64, to bytes: inout [UInt8]) {
        var remaining = value
        for _ in 0..<8 {
            bytes.append(UInt8(remaining & 0xff))
            remaining >>= 8
        }
    }

    private static func appendI64(_ value: Int64, to bytes: inout [UInt8]) {
        appendU64(UInt64(bitPattern: value), to: &bytes)
    }

    private static func readU16(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for index in 0..<4 {
            value |= UInt32(bytes[offset + index]) << (index * 8)
        }
        return value
    }

    private static func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(bytes[offset + index]) << (index * 8)
        }
        return value
    }

    private static func readI64(_ bytes: [UInt8], _ offset: Int) -> Int64 {
        Int64(bitPattern: readU64(bytes, offset))
    }
}
