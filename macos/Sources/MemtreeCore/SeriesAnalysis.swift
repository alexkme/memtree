import Foundation

/// `diff`, `leak`, and `spike` over a group series and host history.
///
/// The ring matches `GroupSeriesCodec.coverage`: 1-minute samples when the
/// window is at most 24 hours and that ring has a sample, otherwise 5-minute.
/// A missing endpoint is null. Nothing here invents a cause from a gap.
enum SeriesAnalysis {
    static let shortHistoryNote = "Not enough history in this window."
    static let hostRiseNote = "No recorded group accounts for the host rise."

    static let leakMinimumOneMinute = 12
    static let leakMinimumFiveMinute = 6
    static let baselineWindowMs: Int64 = 15 * 60 * 1000
    static let mergeWindowMs: Int64 = 5 * 60 * 1000

    static func diff(
        series: GroupSeries?,
        query: GroupCoverageQuery,
        sort: TopSort,
        count: Int
    ) -> DiffReport {
        let coverage = GroupSeriesCodec.coverage(series: series, query: query)
        let window = windowSamples(series: series, query: query, coverage: coverage)
        let groups = diffGroups(series: series, query: query, window: window, sort: sort)
        let listed = limit(groups, count: count)
        let note = listed.isEmpty && coverage.status != "full" ? shortHistoryNote : nil
        return DiffReport(
            sinceMs: query.sinceMs,
            fromMs: window.first?.timestampMs,
            toMs: window.last?.timestampMs,
            sort: sort,
            count: count,
            coverage: coverage,
            note: note,
            groups: listed
        )
    }

    static func leak(
        series: GroupSeries?,
        host: SeriesHostRings,
        query: GroupCoverageQuery,
        count: Int
    ) -> LeakReport {
        let coverage = GroupSeriesCodec.coverage(series: series, query: query)
        let five = coverage.resolution == "5m"
        let window = windowSamples(series: series, query: query, coverage: coverage)
        let horizon = query.nowMs + GroupSeriesCodec.futureSlackMs
        let hosts = hostSamples(host, five: five, horizon: horizon)
        let floor = netFloor(total: lastTotal(in: hosts, sinceMs: query.sinceMs))
        var suspects: [LeakSuspect] = []
        if let series, !query.missing, !query.corrupt {
            let minimum = five ? leakMinimumFiveMinute : leakMinimumOneMinute
            for index in series.ids.indices {
                let points = points(idIndex: index, in: window)
                guard let suspect = leakSuspect(
                    id: series.ids[index],
                    name: displayName(series, index: index),
                    points: points,
                    windowCount: window.count,
                    minimum: minimum,
                    netFloor: floor
                ) else { continue }
                suspects.append(suspect)
            }
        }
        suspects.sort { lhs, rhs in
            if lhs.slopeBytesPerHour != rhs.slopeBytesPerHour {
                return lhs.slopeBytesPerHour > rhs.slopeBytesPerHour
            }
            return utf8Less(lhs.id, rhs.id)
        }
        let listed = limit(suspects, count: count)
        return LeakReport(
            sinceMs: query.sinceMs,
            count: count,
            coverage: coverage,
            note: leakNote(coverage: coverage, suspects: listed, hosts: hosts, sinceMs: query.sinceMs, floor: floor),
            suspects: listed
        )
    }

    static func spike(
        series: GroupSeries?,
        host: SeriesHostRings,
        query: GroupCoverageQuery,
        count: Int
    ) -> SpikeReport {
        let coverage = GroupSeriesCodec.coverage(series: series, query: query)
        let five = coverage.resolution == "5m"
        let horizon = query.nowMs + GroupSeriesCodec.futureSlackMs
        let hosts = hostSamples(host, five: five, horizon: horizon)
        let groups = ringSamples(series: series, query: query, five: five, horizon: horizon)
        let raw = hostEvents(hosts, sinceMs: query.sinceMs, five: five)
        let merged = merge(raw)
        var events: [SpikeEvent] = []
        events.reserveCapacity(merged.count)
        for event in merged {
            events.append(attribute(event, series: series, query: query, groups: groups, five: five))
        }
        events.sort { lhs, rhs in
            if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs < rhs.timestampMs }
            return lhs.metric == .memory && rhs.metric == .cpu
        }
        let listed = count == 0 ? events : Array(events.suffix(max(0, count)))
        let note = listed.isEmpty && coverage.status != "full" ? shortHistoryNote : nil
        return SpikeReport(
            sinceMs: query.sinceMs,
            count: count,
            coverage: coverage,
            note: note,
            events: listed
        )
    }

    private static func diffGroups(
        series: GroupSeries?,
        query: GroupCoverageQuery,
        window: [GroupSample],
        sort: TopSort
    ) -> [DiffGroup] {
        guard let series, !query.missing, !query.corrupt, let first = window.first, let last = window.last else {
            return []
        }
        var indexes = Set<Int>()
        for entry in first.entries + last.entries where series.ids.indices.contains(entry.idIndex) {
            indexes.insert(entry.idIndex)
        }
        let rows = indexes.map { index -> DiffGroup in
            let before = entry(idIndex: index, in: first)
            let after = entry(idIndex: index, in: last)
            let memoryBefore = before?.memoryBytes
            let memoryAfter = after?.memoryBytes
            let cpuBefore = cpuPercent(before)
            let cpuAfter = cpuPercent(after)
            let memoryDelta: Int64?
            if let memoryBefore, let memoryAfter {
                memoryDelta = signed(memoryAfter, memoryBefore)
            } else {
                memoryDelta = nil
            }
            let cpuDelta: Double?
            if let cpuBefore, let cpuAfter {
                cpuDelta = cpuAfter - cpuBefore
            } else {
                cpuDelta = nil
            }
            return DiffGroup(
                id: series.ids[index],
                name: displayName(series, index: index),
                memoryBytesBefore: memoryBefore,
                memoryBytesAfter: memoryAfter,
                memoryDelta: memoryDelta,
                cpuPercentBefore: cpuBefore,
                cpuPercentAfter: cpuAfter,
                cpuDelta: cpuDelta,
                appeared: before == nil,
                disappeared: after == nil
            )
        }
        return rows.sorted { lhs, rhs in
            let left = magnitude(lhs, sort: sort)
            let right = magnitude(rhs, sort: sort)
            switch (left, right) {
            case let (l?, r?) where l != r:
                return l > r
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return utf8Less(lhs.id, rhs.id)
            }
        }
    }

    private static func leakSuspect(
        id: String,
        name: String,
        points: [Observation],
        windowCount: Int,
        minimum: Int,
        netFloor: UInt64
    ) -> LeakSuspect? {
        guard windowCount > 0, points.count * 2 >= windowCount, points.count >= minimum else { return nil }
        guard let start = points.first?.memory, let end = points.last?.memory, end > start else { return nil }
        let net = end - start
        guard net >= netFloor else { return nil }
        guard let slope = leastSquares(points), slope >= Double(UInt64(16) << 20) else { return nil }
        let share = monotonicShare(points)
        let rho = spearman(points)
        let rounded = rho.map(round2)
        let directional = share >= 0.75 || (rounded ?? -1) >= 0.70
        guard directional else { return nil }
        guard !singleStep(points, net: net) else { return nil }
        let confidence: String
        if (rounded ?? -1) >= 0.85, points.count >= minimum {
            confidence = "high"
        } else if (rounded ?? -1) >= 0.70 {
            confidence = "medium"
        } else {
            confidence = "low"
        }
        return LeakSuspect(
            id: id,
            name: name,
            memoryBytesStart: start,
            memoryBytesEnd: end,
            memoryDelta: signed(end, start),
            slopeBytesPerHour: Int64(slope.rounded(.toNearestOrAwayFromZero)),
            monotonicShare: share,
            spearmanRho: rounded,
            confidence: confidence,
            sampleCount: points.count
        )
    }

    private static func leakNote(
        coverage: GroupCoverage,
        suspects: [LeakSuspect],
        hosts: [SeriesHostSample],
        sinceMs: Int64,
        floor: UInt64
    ) -> String? {
        guard suspects.isEmpty else { return nil }
        if coverage.status != "full" { return shortHistoryNote }
        let window = hosts.filter { $0.timestampMs >= sinceMs }
        guard let first = window.first, let last = window.last, window.count >= 2, last.usedBytes > first.usedBytes else {
            return nil
        }
        return last.usedBytes - first.usedBytes >= floor ? hostRiseNote : nil
    }

    private static func hostEvents(_ hosts: [SeriesHostSample], sinceMs: Int64, five: Bool) -> [RawEvent] {
        let limit = five ? 3 : 15
        var events: [RawEvent] = []
        for index in hosts.indices {
            let sample = hosts[index]
            guard sample.timestampMs >= sinceMs else { continue }
            let lookback = hosts[..<index].filter { sample.timestampMs - $0.timestampMs <= baselineWindowMs }
            let recent = Array(lookback.suffix(limit))
            let previous = index > 0 ? hosts[index - 1] : nil
            if let memory = memoryEvent(sample, recent: recent, previous: previous) {
                events.append(memory)
            }
            if let cpu = cpuEvent(sample, recent: recent, previous: previous) {
                events.append(cpu)
            }
        }
        return events
    }

    private static func memoryEvent(
        _ sample: SeriesHostSample,
        recent: [SeriesHostSample],
        previous: SeriesHostSample?
    ) -> RawEvent? {
        let total = sample.totalBytes ?? previous?.totalBytes
        let baselineFloor = max(UInt64(512) << 20, (total ?? 0) / 20)
        let stepFloor = max(UInt64(1) << 30, percent(total ?? 0, numerator: 8, denominator: 100))
        var chosen: (before: UInt64, delta: Int64)?
        let baselineValues = recent.map(\.usedBytes)
        if let baseline = medianUnsigned(baselineValues), sample.usedBytes >= baseline {
            let delta = signed(sample.usedBytes, baseline)
            if delta > 0, UInt64(delta) >= baselineFloor {
                chosen = (baseline, delta)
            }
        }
        if let previous, sample.usedBytes >= previous.usedBytes {
            let delta = signed(sample.usedBytes, previous.usedBytes)
            if delta > 0, UInt64(delta) >= stepFloor, chosen == nil || delta > chosen!.delta {
                chosen = (previous.usedBytes, delta)
            }
        }
        guard let chosen else { return nil }
        return RawEvent(
            timestampMs: sample.timestampMs,
            metric: .memory,
            beforeBytes: chosen.before,
            afterBytes: sample.usedBytes,
            deltaBytes: chosen.delta,
            beforeCPU: nil,
            afterCPU: nil,
            deltaCPU: nil
        )
    }

    private static func cpuEvent(
        _ sample: SeriesHostSample,
        recent: [SeriesHostSample],
        previous: SeriesHostSample?
    ) -> RawEvent? {
        guard let current = sample.cpuPercent else { return nil }
        var chosen: (before: Double, delta: Double)?
        let baselineValues = recent.compactMap(\.cpuPercent)
        if let baseline = medianDouble(baselineValues) {
            let delta = current - baseline
            if delta >= 30, current >= 50 {
                chosen = (baseline, delta)
            }
        }
        if let previousCPU = previous?.cpuPercent {
            let delta = current - previousCPU
            if delta >= 40, chosen == nil || delta > chosen!.delta {
                chosen = (previousCPU, delta)
            }
        }
        guard let chosen else { return nil }
        return RawEvent(
            timestampMs: sample.timestampMs,
            metric: .cpu,
            beforeBytes: nil,
            afterBytes: nil,
            deltaBytes: nil,
            beforeCPU: chosen.before,
            afterCPU: current,
            deltaCPU: chosen.delta
        )
    }

    /// Same-metric events within five minutes become one. The kept sample is the
    /// earliest moment the merged run reached its largest `after`.
    private static func merge(_ events: [RawEvent]) -> [RawEvent] {
        let ordered = events.sorted { lhs, rhs in
            if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs < rhs.timestampMs }
            return lhs.metric.rawValue < rhs.metric.rawValue
        }
        var clusters: [[RawEvent]] = []
        for event in ordered {
            if let index = clusters.lastIndex(where: { $0.last?.metric == event.metric }),
               let previous = clusters[index].last,
               event.timestampMs - previous.timestampMs <= mergeWindowMs {
                clusters[index].append(event)
                continue
            }
            clusters.append([event])
        }
        return clusters.map { cluster in
            cluster.max { lhs, rhs in
                let left = afterRank(lhs)
                let right = afterRank(rhs)
                if left != right { return left < right }
                return lhs.timestampMs > rhs.timestampMs
            } ?? cluster[0]
        }
    }

    private static func attribute(
        _ event: RawEvent,
        series: GroupSeries?,
        query: GroupCoverageQuery,
        groups: [GroupSample],
        five: Bool
    ) -> SpikeEvent {
        let causes: [SpikeCause]
        let unexplainedBytes: Int64?
        let unexplainedCPU: Double?
        if event.metric == .memory, let hostDelta = event.deltaBytes {
            let chosen = memoryCauses(at: event.timestampMs, hostDelta: hostDelta, series: series, query: query, groups: groups, five: five)
            causes = chosen
            unexplainedBytes = unexplained(hostDelta, causes.map(\.memoryDelta))
            unexplainedCPU = nil
        } else if let hostDelta = event.deltaCPU {
            let chosen = cpuCauses(at: event.timestampMs, series: series, query: query, groups: groups, five: five)
            causes = chosen
            unexplainedBytes = nil
            unexplainedCPU = unexplained(hostDelta, causes.compactMap(\.cpuDelta))
        } else {
            causes = []
            unexplainedBytes = nil
            unexplainedCPU = nil
        }
        return SpikeEvent(
            timestampMs: event.timestampMs,
            metric: event.metric,
            beforeBytes: event.beforeBytes,
            afterBytes: event.afterBytes,
            deltaBytes: event.deltaBytes,
            beforeCPU: event.beforeCPU,
            afterCPU: event.afterCPU,
            deltaCPU: event.deltaCPU,
            groups: causes,
            unexplainedBytes: unexplainedBytes,
            unexplainedCPU: unexplainedCPU
        )
    }

    private static func memoryCauses(
        at timestamp: Int64,
        hostDelta: Int64,
        series: GroupSeries?,
        query: GroupCoverageQuery,
        groups: [GroupSample],
        five: Bool
    ) -> [SpikeCause] {
        guard let series, !query.missing, !query.corrupt,
              let sample = groups.last(where: { $0.timestampMs == timestamp }) else { return [] }
        let limit = five ? 3 : 15
        var rows: [SpikeCause] = []
        for entry in sample.entries where series.ids.indices.contains(entry.idIndex) {
            let history = groupMemory(idIndex: entry.idIndex, before: timestamp, in: groups, limit: limit)
            guard let baseline = medianUnsigned(history) else { continue }
            let delta = signed(entry.memoryBytes, baseline)
            rows.append(SpikeCause(
                id: series.ids[entry.idIndex],
                name: displayName(series, index: entry.idIndex),
                memoryBefore: baseline,
                memoryAfter: entry.memoryBytes,
                memoryDelta: delta,
                cpuBefore: nil,
                cpuAfter: nil,
                cpuDelta: nil
            ))
        }
        rows.sort { lhs, rhs in
            let left = lhs.memoryDelta ?? .min
            let right = rhs.memoryDelta ?? .min
            if left != right { return left > right }
            return utf8Less(lhs.id, rhs.id)
        }
        return rows.enumerated().compactMap { index, row in
            let delta = row.memoryDelta ?? 0
            let explains = atLeastPercent(delta, of: hostDelta, percent: 10)
            return explains || index < 5 ? row : nil
        }
    }

    private static func cpuCauses(
        at timestamp: Int64,
        series: GroupSeries?,
        query: GroupCoverageQuery,
        groups: [GroupSample],
        five: Bool
    ) -> [SpikeCause] {
        guard let series, !query.missing, !query.corrupt,
              let sample = groups.last(where: { $0.timestampMs == timestamp }) else { return [] }
        let limit = five ? 3 : 15
        var rows: [SpikeCause] = []
        for entry in sample.entries where series.ids.indices.contains(entry.idIndex) {
            guard let after = cpuPercent(entry) else { continue }
            let history = groupCPU(idIndex: entry.idIndex, before: timestamp, in: groups, limit: limit)
            guard let baseline = medianDouble(history) else { continue }
            rows.append(SpikeCause(
                id: series.ids[entry.idIndex],
                name: displayName(series, index: entry.idIndex),
                memoryBefore: nil,
                memoryAfter: nil,
                memoryDelta: nil,
                cpuBefore: baseline,
                cpuAfter: after,
                cpuDelta: after - baseline
            ))
        }
        rows.sort { lhs, rhs in
            let left = lhs.cpuDelta ?? -.greatestFiniteMagnitude
            let right = rhs.cpuDelta ?? -.greatestFiniteMagnitude
            if left != right { return left > right }
            return utf8Less(lhs.id, rhs.id)
        }
        return rows.enumerated().compactMap { index, row in
            (row.cpuDelta ?? 0) >= 5 || index < 5 ? row : nil
        }
    }

    private static func windowSamples(
        series: GroupSeries?,
        query: GroupCoverageQuery,
        coverage: GroupCoverage
    ) -> [GroupSample] {
        let horizon = query.nowMs + GroupSeriesCodec.futureSlackMs
        return ringSamples(series: series, query: query, five: coverage.resolution == "5m", horizon: horizon)
            .filter { $0.timestampMs >= query.sinceMs }
    }

    private static func ringSamples(
        series: GroupSeries?,
        query: GroupCoverageQuery,
        five: Bool,
        horizon: Int64
    ) -> [GroupSample] {
        guard let series, !query.missing, !query.corrupt else { return [] }
        let chosen = five ? series.fiveMinute : series.oneMinute
        return dedupe(chosen.filter { $0.timestampMs > 0 && $0.timestampMs <= horizon })
    }

    private static func hostSamples(_ host: SeriesHostRings, five: Bool, horizon: Int64) -> [SeriesHostSample] {
        let chosen = five ? host.fiveMinute : host.oneMinute
        return dedupe(chosen.filter { $0.timestampMs > 0 && $0.timestampMs <= horizon })
    }

    private static func points(idIndex: Int, in samples: [GroupSample]) -> [Observation] {
        samples.compactMap { sample in
            guard let entry = entry(idIndex: idIndex, in: sample) else { return nil }
            return Observation(timestampMs: sample.timestampMs, memory: entry.memoryBytes, cpuCenti: entry.cpuCenti, cpuValid: entry.cpuValid)
        }
    }

    private static func entry(idIndex: Int, in sample: GroupSample) -> GroupEntry? {
        sample.entries.last { $0.idIndex == idIndex }
    }

    private static func cpuPercent(_ entry: GroupEntry?) -> Double? {
        guard let entry, entry.cpuValid else { return nil }
        return Double(entry.cpuCenti) / 100
    }

    private static func groupMemory(idIndex: Int, before timestamp: Int64, in samples: [GroupSample], limit: Int) -> [UInt64] {
        let values = samples.compactMap { sample -> UInt64? in
            guard sample.timestampMs < timestamp, timestamp - sample.timestampMs <= baselineWindowMs else { return nil }
            return entry(idIndex: idIndex, in: sample)?.memoryBytes
        }
        return Array(values.suffix(limit))
    }

    private static func groupCPU(idIndex: Int, before timestamp: Int64, in samples: [GroupSample], limit: Int) -> [Double] {
        let values = samples.compactMap { sample -> Double? in
            guard sample.timestampMs < timestamp, timestamp - sample.timestampMs <= baselineWindowMs else { return nil }
            return cpuPercent(entry(idIndex: idIndex, in: sample))
        }
        return Array(values.suffix(limit))
    }

    private static func leastSquares(_ points: [Observation]) -> Double? {
        guard points.count >= 2 else { return nil }
        let origin = points[0].timestampMs
        let hours = points.map { Double($0.timestampMs - origin) / 3_600_000 }
        let memory = points.map { Double($0.memory) }
        let count = Double(points.count)
        let meanT = hours.reduce(0, +) / count
        let meanM = memory.reduce(0, +) / count
        var variance = 0.0
        var covariance = 0.0
        for index in hours.indices {
            let deltaT = hours[index] - meanT
            variance += deltaT * deltaT
            covariance += deltaT * (memory[index] - meanM)
        }
        guard variance > 0 else { return nil }
        let slope = covariance / variance
        return slope.isFinite ? slope : nil
    }

    private static func monotonicShare(_ points: [Observation]) -> Double {
        guard points.count >= 2 else { return 0 }
        let floor = -Int64(UInt64(8) << 20)
        var ok = 0
        for index in 1..<points.count {
            if signed(points[index].memory, points[index - 1].memory) >= floor {
                ok += 1
            }
        }
        return Double(ok) / Double(points.count - 1)
    }

    private static func singleStep(_ points: [Observation], net: UInt64) -> Bool {
        guard points.count >= 2, net > 0 else { return false }
        var largest: UInt64 = 0
        for index in 1..<points.count {
            let delta = signed(points[index].memory, points[index - 1].memory)
            if delta > 0 {
                largest = max(largest, UInt64(delta))
            }
        }
        return holdsMost(largest, of: net)
    }

    private static func spearman(_ points: [Observation]) -> Double? {
        guard points.count >= 2 else { return nil }
        let time = ranks(points.map { Double($0.timestampMs) })
        let memory = ranks(points.map { Double($0.memory) })
        return pearson(time, memory)
    }

    private static func ranks(_ values: [Double]) -> [Double] {
        var order = Array(values.indices)
        order.sort { lhs, rhs in
            if values[lhs] != values[rhs] { return values[lhs] < values[rhs] }
            return lhs < rhs
        }
        var result = Array(repeating: 0.0, count: values.count)
        var index = 0
        while index < order.count {
            var end = index
            while end + 1 < order.count, values[order[end + 1]] == values[order[index]] {
                end += 1
            }
            let average = Double(index + 1 + end + 1) / 2
            for cursor in index...end {
                result[order[cursor]] = average
            }
            index = end + 1
        }
        return result
    }

    private static func pearson(_ xs: [Double], _ ys: [Double]) -> Double? {
        guard xs.count == ys.count, xs.count >= 2 else { return nil }
        let count = Double(xs.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = ys.reduce(0, +) / count
        var numerator = 0.0
        var dx = 0.0
        var dy = 0.0
        for index in xs.indices {
            let x = xs[index] - meanX
            let y = ys[index] - meanY
            numerator += x * y
            dx += x * x
            dy += y * y
        }
        let denominator = (dx * dy).squareRoot()
        guard denominator > 0, denominator.isFinite else { return nil }
        let value = numerator / denominator
        return value.isFinite ? value : nil
    }

    private static func lastTotal(in hosts: [SeriesHostSample], sinceMs: Int64) -> UInt64? {
        hosts.last { $0.timestampMs >= sinceMs && $0.totalBytes != nil }?.totalBytes ?? nil
    }

    private static func netFloor(total: UInt64?) -> UInt64 {
        max(UInt64(64) << 20, (total ?? 0) / 200)
    }

    private static func percent(_ total: UInt64, numerator: UInt64, denominator: UInt64) -> UInt64 {
        guard denominator > 0 else { return 0 }
        if total > UInt64.max / numerator { return UInt64.max / denominator }
        return total * numerator / denominator
    }

    private static func holdsMost(_ largest: UInt64, of net: UInt64) -> Bool {
        guard largest > 0, net > 0 else { return false }
        if largest > UInt64.max / 10 { return true }
        if net > UInt64.max / 7 { return false }
        return largest * 10 >= net * 7
    }

    private static func atLeastPercent(_ part: Int64, of whole: Int64, percent: Int64) -> Bool {
        guard part > 0, whole > 0, percent > 0 else { return false }
        if part > Int64.max / 100 { return true }
        if whole > Int64.max / percent { return false }
        return part * 100 >= whole * percent
    }

    private static func unexplained(_ host: Int64, _ parts: [Int64?]) -> Int64 {
        var sum: Int64 = 0
        for part in parts {
            guard let part else { continue }
            if part > 0, sum > Int64.max - part {
                sum = Int64.max
            } else if part < 0, sum < Int64.min - part {
                sum = Int64.min
            } else {
                sum += part
            }
        }
        return host > sum ? host - sum : 0
    }

    private static func unexplained(_ host: Double, _ parts: [Double]) -> Double {
        let sum = parts.reduce(0, +)
        let value = host - sum
        return value > 0 ? value : 0
    }

    private static func magnitude(_ group: DiffGroup, sort: TopSort) -> Double? {
        switch sort {
        case .memory:
            guard let delta = group.memoryDelta else { return nil }
            return abs(Double(delta))
        case .cpu:
            guard let delta = group.cpuDelta else { return nil }
            return abs(delta)
        }
    }

    private static func afterRank(_ event: RawEvent) -> Double {
        switch event.metric {
        case .memory:
            return Double(event.afterBytes ?? 0)
        case .cpu:
            return event.afterCPU ?? 0
        }
    }

    private static func medianUnsigned(_ values: [UInt64]) -> UInt64? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[mid] }
        let low = sorted[mid - 1]
        let high = sorted[mid]
        return low / 2 + high / 2 + ((low % 2) + (high % 2)) / 2
    }

    private static func medianDouble(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[mid] }
        return (sorted[mid - 1] + sorted[mid]) / 2
    }

    private static func signed(_ after: UInt64, _ before: UInt64) -> Int64 {
        if after >= before {
            let delta = after - before
            return delta > UInt64(Int64.max) ? Int64.max : Int64(delta)
        }
        let delta = before - after
        return delta > UInt64(Int64.max) ? Int64.min : -Int64(delta)
    }

    private static func round2(_ value: Double) -> Double {
        (value * 100).rounded(.toNearestOrAwayFromZero) / 100
    }

    private static func displayName(_ series: GroupSeries, index: Int) -> String {
        if series.names.indices.contains(index), !series.names[index].isEmpty {
            return series.names[index]
        }
        return series.ids[index]
    }

    private static func utf8Less(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    private static func dedupe(_ samples: [GroupSample]) -> [GroupSample] {
        var last: [Int64: GroupSample] = [:]
        var order: [Int64] = []
        for sample in samples {
            if last[sample.timestampMs] == nil { order.append(sample.timestampMs) }
            last[sample.timestampMs] = sample
        }
        order.sort()
        return order.compactMap { last[$0] }
    }

    private static func dedupe(_ samples: [SeriesHostSample]) -> [SeriesHostSample] {
        var last: [Int64: SeriesHostSample] = [:]
        var order: [Int64] = []
        for sample in samples {
            if last[sample.timestampMs] == nil { order.append(sample.timestampMs) }
            last[sample.timestampMs] = sample
        }
        order.sort()
        return order.compactMap { last[$0] }
    }

    private static func limit<T>(_ rows: [T], count: Int) -> [T] {
        count == 0 ? rows : Array(rows.prefix(max(0, count)))
    }
}

struct SeriesHostSample: Equatable {
    var timestampMs: Int64
    var usedBytes: UInt64
    var totalBytes: UInt64?
    var cpuPercent: Double?

    init(timestampMs: Int64, usedBytes: UInt64, totalBytes: UInt64?, cpuPercent: Double?) {
        self.timestampMs = timestampMs
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.cpuPercent = cpuPercent
    }

    init(_ sample: HistorySample) {
        self.init(
            timestampMs: Int64((sample.timestamp.timeIntervalSince1970 * 1000).rounded()),
            usedBytes: sample.usedBytes,
            totalBytes: sample.totalBytes,
            cpuPercent: sample.cpuPercent
        )
    }
}

struct SeriesHostRings: Equatable {
    var oneMinute: [SeriesHostSample]
    var fiveMinute: [SeriesHostSample]

    init(oneMinute: [SeriesHostSample] = [], fiveMinute: [SeriesHostSample] = []) {
        self.oneMinute = oneMinute
        self.fiveMinute = fiveMinute
    }
}

struct DiffGroup: Equatable {
    var id: String
    var name: String
    var memoryBytesBefore: UInt64?
    var memoryBytesAfter: UInt64?
    var memoryDelta: Int64?
    var cpuPercentBefore: Double?
    var cpuPercentAfter: Double?
    var cpuDelta: Double?
    var appeared: Bool
    var disappeared: Bool
}

struct DiffReport: Equatable {
    var sinceMs: Int64
    var fromMs: Int64?
    var toMs: Int64?
    var sort: TopSort
    var count: Int
    var coverage: GroupCoverage
    var note: String?
    var groups: [DiffGroup]
}

struct LeakSuspect: Equatable {
    var id: String
    var name: String
    var memoryBytesStart: UInt64
    var memoryBytesEnd: UInt64
    var memoryDelta: Int64
    var slopeBytesPerHour: Int64
    var monotonicShare: Double
    var spearmanRho: Double?
    var confidence: String
    var sampleCount: Int
}

struct LeakReport: Equatable {
    var sinceMs: Int64
    var count: Int
    var coverage: GroupCoverage
    var note: String?
    var suspects: [LeakSuspect]
}

enum SpikeMetric: String, Equatable {
    case memory
    case cpu
}

struct SpikeCause: Equatable {
    var id: String
    var name: String
    var memoryBefore: UInt64?
    var memoryAfter: UInt64?
    var memoryDelta: Int64?
    var cpuBefore: Double?
    var cpuAfter: Double?
    var cpuDelta: Double?
}

struct SpikeEvent: Equatable {
    var timestampMs: Int64
    var metric: SpikeMetric
    var beforeBytes: UInt64?
    var afterBytes: UInt64?
    var deltaBytes: Int64?
    var beforeCPU: Double?
    var afterCPU: Double?
    var deltaCPU: Double?
    var groups: [SpikeCause]
    var unexplainedBytes: Int64?
    var unexplainedCPU: Double?
}

struct SpikeReport: Equatable {
    var sinceMs: Int64
    var count: Int
    var coverage: GroupCoverage
    var note: String?
    var events: [SpikeEvent]
}

private struct Observation {
    var timestampMs: Int64
    var memory: UInt64
    var cpuCenti: Int
    var cpuValid: Bool
}

private struct RawEvent {
    var timestampMs: Int64
    var metric: SpikeMetric
    var beforeBytes: UInt64?
    var afterBytes: UInt64?
    var deltaBytes: Int64?
    var beforeCPU: Double?
    var afterCPU: Double?
    var deltaCPU: Double?
}

enum SeriesFormat {
    static func diffResult(
        series: GroupSeriesLoad,
        since: Date?,
        sort: TopSort,
        count: Int,
        json: Bool,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        let report = SeriesAnalysis.diff(
            series: series.series,
            query: query(series, since: since ?? now.addingTimeInterval(-CLIDefaults.diffSince), now: now),
            sort: sort,
            count: count
        )
        let text = json
            ? diffJSON(report, toolVersion: toolVersion, now: now)
            : diffText(report)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    static func leakResult(
        series: GroupSeriesLoad,
        host: SeriesHostRings,
        since: Date?,
        count: Int,
        json: Bool,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        let report = SeriesAnalysis.leak(
            series: series.series,
            host: host,
            query: query(series, since: since ?? now.addingTimeInterval(-CLIDefaults.daySince), now: now),
            count: count
        )
        let text = json
            ? leakJSON(report, toolVersion: toolVersion, now: now)
            : leakText(report)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    static func spikeResult(
        series: GroupSeriesLoad,
        host: SeriesHostRings,
        since: Date?,
        count: Int,
        json: Bool,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        let report = SeriesAnalysis.spike(
            series: series.series,
            host: host,
            query: query(series, since: since ?? now.addingTimeInterval(-CLIDefaults.daySince), now: now),
            count: count
        )
        let text = json
            ? spikeJSON(report, toolVersion: toolVersion, now: now)
            : spikeText(report)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    static func diffJSON(_ report: DiffReport, toolVersion: String, now: Date) -> String {
        let data: [String: Any] = [
            "count": report.count,
            "coverage": FindFormat.coverageObject(report.coverage, note: report.note),
            "from": jsonTime(report.fromMs),
            "groups": report.groups.map(diffGroup),
            "since": jsonTime(report.sinceMs),
            "sort": report.sort.rawValue,
            "to": jsonTime(report.toMs)
        ]
        return CLIJSON.success(command: "diff", data: data, toolVersion: toolVersion, now: now)
    }

    static func leakJSON(_ report: LeakReport, toolVersion: String, now: Date) -> String {
        let data: [String: Any] = [
            "count": report.count,
            "coverage": FindFormat.coverageObject(report.coverage, note: report.note),
            "since": jsonTime(report.sinceMs),
            "suspects": report.suspects.map(suspect)
        ]
        return CLIJSON.success(command: "leak", data: data, toolVersion: toolVersion, now: now)
    }

    static func spikeJSON(_ report: SpikeReport, toolVersion: String, now: Date) -> String {
        let data: [String: Any] = [
            "count": report.count,
            "coverage": FindFormat.coverageObject(report.coverage, note: report.note),
            "events": report.events.map(event),
            "since": jsonTime(report.sinceMs)
        ]
        return CLIJSON.success(command: "spike", data: data, toolVersion: toolVersion, now: now)
    }

    static func diffText(_ report: DiffReport) -> String {
        var lines = ["\(report.sort.rawValue)  \(span(report.fromMs, report.toMs))  \(report.groups.count) groups"]
        for group in report.groups {
            switch report.sort {
            case .memory:
                lines.append(memoryLine(group))
            case .cpu:
                lines.append(cpuLine(group))
            }
        }
        if let note = report.note { lines.append(note) }
        return lines.joined(separator: "\n")
    }

    static func leakText(_ report: LeakReport) -> String {
        var lines = ["\(report.suspects.count) suspects  \(report.coverage.resolution)"]
        for suspect in report.suspects {
            let slope = signedBytes(suspect.slopeBytesPerHour) + "/h"
            lines.append("\(suspect.name)  \(signedBytes(suspect.memoryDelta))  \(slope)  \(suspect.confidence)")
        }
        if let note = report.note { lines.append(note) }
        return lines.joined(separator: "\n")
    }

    static func spikeText(_ report: SpikeReport) -> String {
        var lines = ["\(report.events.count) events"]
        for event in report.events {
            let when = isoString(event.timestampMs) ?? "—"
            switch event.metric {
            case .memory:
                lines.append(
                    "\(when)  memory  \(signedBytes(event.deltaBytes ?? 0))  \(bytes(event.beforeBytes)) -> \(bytes(event.afterBytes))"
                )
                for group in event.groups {
                    lines.append("  \(group.name)  \(signedBytes(group.memoryDelta ?? 0))")
                }
                if let unexplained = event.unexplainedBytes {
                    lines.append("  unexplained  \(ByteFormat.string(UInt64(unexplained)))")
                }
            case .cpu:
                lines.append(
                    "\(when)  cpu  \(signedPoints(event.deltaCPU ?? 0))  \(points(event.beforeCPU)) -> \(points(event.afterCPU))"
                )
                for group in event.groups {
                    lines.append("  \(group.name)  \(signedPoints(group.cpuDelta ?? 0))")
                }
                if let unexplained = event.unexplainedCPU {
                    lines.append("  unexplained  \(String(format: "%.1f", unexplained))")
                }
            }
        }
        if let note = report.note { lines.append(note) }
        return lines.joined(separator: "\n")
    }

    private static func query(_ series: GroupSeriesLoad, since: Date, now: Date) -> GroupCoverageQuery {
        GroupCoverageQuery(
            missing: series.missing,
            corrupt: series.corrupt,
            oneMinuteEnabled: true,
            sinceMs: milliseconds(since),
            nowMs: milliseconds(now)
        )
    }

    private static func diffGroup(_ group: DiffGroup) -> [String: Any] {
        [
            "appeared": group.appeared,
            "cpuDelta": CLIJSON.decimal(group.cpuDelta),
            "cpuPercentAfter": CLIJSON.decimal(group.cpuPercentAfter),
            "cpuPercentBefore": CLIJSON.decimal(group.cpuPercentBefore),
            "disappeared": group.disappeared,
            "id": group.id,
            "memoryBytesAfter": CLIJSON.bytes(group.memoryBytesAfter),
            "memoryBytesBefore": CLIJSON.bytes(group.memoryBytesBefore),
            "memoryDelta": signedNumber(group.memoryDelta),
            "name": group.name
        ]
    }

    private static func suspect(_ suspect: LeakSuspect) -> [String: Any] {
        [
            "confidence": suspect.confidence,
            "id": suspect.id,
            "memoryBytesEnd": suspect.memoryBytesEnd,
            "memoryBytesStart": suspect.memoryBytesStart,
            "memoryDelta": suspect.memoryDelta,
            "monotonicShare": decimal(suspect.monotonicShare, places: 2),
            "name": suspect.name,
            "sampleCount": suspect.sampleCount,
            "slopeBytesPerHour": suspect.slopeBytesPerHour,
            "spearmanRho": suspect.spearmanRho.map { decimal($0, places: 2) } ?? NSNull()
        ]
    }

    private static func event(_ event: SpikeEvent) -> [String: Any] {
        var object: [String: Any] = [
            "after": event.metric == .memory ? CLIJSON.bytes(event.afterBytes) : CLIJSON.decimal(event.afterCPU),
            "before": event.metric == .memory ? CLIJSON.bytes(event.beforeBytes) : CLIJSON.decimal(event.beforeCPU),
            "delta": event.metric == .memory ? signedNumber(event.deltaBytes) : CLIJSON.decimal(event.deltaCPU),
            "groups": event.groups.map { cause($0, metric: event.metric) },
            "metric": event.metric.rawValue,
            "timestamp": jsonTime(event.timestampMs)
        ]
        if event.metric == .memory {
            object["unexplainedBytes"] = signedNumber(event.unexplainedBytes)
        } else {
            object["unexplainedCpu"] = CLIJSON.decimal(event.unexplainedCPU)
        }
        return object
    }

    private static func cause(_ cause: SpikeCause, metric: SpikeMetric) -> [String: Any] {
        switch metric {
        case .memory:
            return [
                "after": CLIJSON.bytes(cause.memoryAfter),
                "before": CLIJSON.bytes(cause.memoryBefore),
                "delta": signedNumber(cause.memoryDelta),
                "id": cause.id,
                "name": cause.name
            ]
        case .cpu:
            return [
                "after": CLIJSON.decimal(cause.cpuAfter),
                "before": CLIJSON.decimal(cause.cpuBefore),
                "delta": CLIJSON.decimal(cause.cpuDelta),
                "id": cause.id,
                "name": cause.name
            ]
        }
    }

    private static func memoryLine(_ group: DiffGroup) -> String {
        if group.appeared {
            return "\(group.name)  appeared  — -> \(bytes(group.memoryBytesAfter))"
        }
        if group.disappeared {
            return "\(group.name)  disappeared  \(bytes(group.memoryBytesBefore)) -> —"
        }
        return "\(group.name)  \(signedBytes(group.memoryDelta ?? 0))  \(bytes(group.memoryBytesBefore)) -> \(bytes(group.memoryBytesAfter))"
    }

    private static func cpuLine(_ group: DiffGroup) -> String {
        if group.appeared {
            return "\(group.name)  appeared  — -> \(points(group.cpuPercentAfter))"
        }
        if group.disappeared {
            return "\(group.name)  disappeared  \(points(group.cpuPercentBefore)) -> —"
        }
        return "\(group.name)  \(signedPoints(group.cpuDelta ?? 0))  \(points(group.cpuPercentBefore)) -> \(points(group.cpuPercentAfter))"
    }

    private static func span(_ from: Int64?, _ to: Int64?) -> String {
        guard let start = isoString(from), let end = isoString(to) else { return "no samples" }
        return "\(start) -> \(end)"
    }

    private static func bytes(_ value: UInt64?) -> String {
        guard let value else { return "—" }
        return ByteFormat.string(value)
    }

    private static func points(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f%%", value)
    }

    private static func signedBytes(_ value: Int64) -> String {
        if value < 0 {
            let magnitude = value == Int64.min ? UInt64(Int64.max) + 1 : UInt64(-value)
            return "-" + ByteFormat.string(magnitude)
        }
        return "+" + ByteFormat.string(UInt64(value))
    }

    private static func signedPoints(_ value: Double) -> String {
        String(format: "%+.1f", value)
    }

    private static func signedNumber(_ value: Int64?) -> Any {
        guard let value else { return NSNull() }
        return value
    }

    private static func decimal(_ value: Double, places: Int) -> Any {
        let scale = pow(10, Double(places))
        let rounded = (value * scale).rounded(.toNearestOrAwayFromZero) / scale
        return NSDecimalNumber(string: String(format: "%.\(places)f", rounded))
    }

    private static func isoString(_ milliseconds: Int64?) -> String? {
        guard let milliseconds else { return nil }
        return CLIJSON.iso(Date(timeIntervalSince1970: Double(milliseconds) / 1000))
    }

    private static func jsonTime(_ milliseconds: Int64?) -> Any {
        isoString(milliseconds) ?? NSNull()
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}
