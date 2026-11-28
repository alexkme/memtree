import Foundation

public struct ProcessCPUBaseline: Equatable, Sendable {
    public var takenAt: Date
    public var nanosByPID: [Int32: UInt64]

    public init(takenAt: Date, nanosByPID: [Int32: UInt64]) {
        self.takenAt = takenAt
        self.nanosByPID = nanosByPID
    }
}

public enum ProcessCPU {
    /// 누적 시간 차이 ÷ 경과 시간 ÷ 논리 코어 수. 이전 샘플이 없으면 비운다.
    public static func percents(
        previous: ProcessCPUBaseline,
        samples: [ProcessSample],
        now: Date,
        logicalCPU: Int
    ) -> [Int32: Double] {
        let elapsed = now.timeIntervalSince(previous.takenAt)
        guard elapsed >= 0.05, logicalCPU > 0 else { return [:] }
        var result: [Int32: Double] = [:]
        for sample in samples {
            guard let nanos = sample.cpuNanos,
                  let before = previous.nanosByPID[sample.pid],
                  nanos >= before else { continue }
            let delta = Double(nanos - before)
            let percent = delta / (elapsed * 1_000_000_000) / Double(logicalCPU) * 100
            if percent.isFinite, percent >= 0 {
                result[sample.pid] = percent
            }
        }
        return result
    }
}

public struct ProcessSnapshot: Sendable {
    public var groups: [ProcessGroup]
    public var takenAt: Date
    public var baseline: ProcessCPUBaseline

    public init(groups: [ProcessGroup], takenAt: Date, baseline: ProcessCPUBaseline) {
        self.groups = groups
        self.takenAt = takenAt
        self.baseline = baseline
    }
}

public enum ProcessSnapshotter {
    public static func baseline(_ samples: [ProcessSample], at date: Date) -> ProcessCPUBaseline {
        var nanos: [Int32: UInt64] = [:]
        for sample in samples {
            if let cpuNanos = sample.cpuNanos { nanos[sample.pid] = cpuNanos }
        }
        return ProcessCPUBaseline(takenAt: date, nanosByPID: nanos)
    }

    public static func capture(previous: ProcessCPUBaseline?, waitIfNeeded: Bool) -> ProcessSnapshot {
        var samples = ProcessCollector.sample()
        var now = Date()
        let cores = HostSampler.logicalCPUCount()
        let cpu: [Int32: Double]
        if let previous, now.timeIntervalSince(previous.takenAt) >= 0.2 {
            cpu = ProcessCPU.percents(previous: previous, samples: samples, now: now, logicalCPU: cores)
        } else if waitIfNeeded {
            let first = baseline(samples, at: now)
            Thread.sleep(forTimeInterval: 0.35)
            samples = ProcessCollector.sample()
            now = Date()
            cpu = ProcessCPU.percents(previous: first, samples: samples, now: now, logicalCPU: cores)
        } else {
            cpu = [:]
        }
        return ProcessSnapshot(
            groups: ProcessGrouping.group(ProcessNaming.annotate(samples), cpuPercentByPID: cpu),
            takenAt: now,
            baseline: baseline(samples, at: now)
        )
    }
}
