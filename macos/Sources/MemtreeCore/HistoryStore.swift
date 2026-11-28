import Foundation

public struct HistorySample: Equatable, Sendable, Codable {
    public var timestamp: Date
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public var swapUsed: UInt64
    public var swapTotal: UInt64
    public var cpuPercent: Double?
    public var pressure: MemoryPressure

    public init(
        timestamp: Date,
        usedBytes: UInt64,
        totalBytes: UInt64,
        swapUsed: UInt64,
        swapTotal: UInt64,
        cpuPercent: Double?,
        pressure: MemoryPressure
    ) {
        self.timestamp = timestamp
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.swapUsed = swapUsed
        self.swapTotal = swapTotal
        self.cpuPercent = cpuPercent
        self.pressure = pressure
    }

    public init(snapshot: HostSnapshot) {
        self.init(
            timestamp: snapshot.capturedAt,
            usedBytes: snapshot.usedBytes,
            totalBytes: snapshot.totalBytes,
            swapUsed: snapshot.swapUsedBytes,
            swapTotal: snapshot.swapTotalBytes,
            cpuPercent: snapshot.cpuPercent,
            pressure: snapshot.pressure
        )
    }
}

public final class HistoryStore: @unchecked Sendable {
    public static let oneMinuteCapacity = 1440
    public static let fiveMinuteCapacity = 2016

    private let lock = NSLock()
    private var oneMinute = RingBuffer<HistorySample>(capacity: HistoryStore.oneMinuteCapacity)
    private var fiveMinute = RingBuffer<HistorySample>(capacity: HistoryStore.fiveMinuteCapacity)
    private var pending: [HistorySample] = []
    private var lastTimestamp: Date?
    private let directory: URL?

    public init(directory: URL?) {
        self.directory = directory
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            load(from: directory)
        }
    }

    public func record(_ sample: HistorySample, minimumInterval: TimeInterval = 45) {
        lock.lock()
        defer { lock.unlock() }
        if let lastTimestamp {
            let gap = sample.timestamp.timeIntervalSince(lastTimestamp)
            if gap < minimumInterval { return }
            if gap > 90 { pending.removeAll() }
        }
        lastTimestamp = sample.timestamp
        oneMinute.append(sample)
        pending.append(sample)
        if pending.count >= 5 {
            fiveMinute.append(Self.average(pending))
            pending.removeAll()
        }
        persistLocked()
    }

    public func samples(bucket: HistoryBucket) -> [HistorySample] {
        lock.lock()
        defer { lock.unlock() }
        switch bucket {
        case .oneMinute: return oneMinute.elements
        case .fiveMinute: return fiveMinute.elements
        }
    }

    static func average(_ samples: [HistorySample]) -> HistorySample {
        precondition(!samples.isEmpty)
        let count = UInt64(samples.count)
        let used = samples.reduce(UInt64(0)) { $0 &+ $1.usedBytes } / count
        let swapUsed = samples.reduce(UInt64(0)) { $0 &+ $1.swapUsed } / count
        let cpuValues = samples.compactMap(\.cpuPercent)
        let cpu = cpuValues.isEmpty ? nil : cpuValues.reduce(0, +) / Double(cpuValues.count)
        let pressure = samples.map(\.pressure).max { $0.rank < $1.rank } ?? .normal
        let last = samples[samples.count - 1]
        return HistorySample(
            timestamp: last.timestamp,
            usedBytes: used,
            totalBytes: last.totalBytes,
            swapUsed: swapUsed,
            swapTotal: last.swapTotal,
            cpuPercent: cpu,
            pressure: pressure
        )
    }

    private func load(from directory: URL) {
        let url = directory.appendingPathComponent("history.bin")
        guard let data = try? Data(contentsOf: url),
              let decoded = HistoryCodec.decode(data) else { return }
        for sample in decoded.one { oneMinute.append(sample) }
        for sample in decoded.five { fiveMinute.append(sample) }
        lastTimestamp = decoded.one.last?.timestamp
    }

    private func persistLocked() {
        guard let directory else { return }
        let data = HistoryCodec.encode(one: oneMinute.elements, five: fiveMinute.elements)
        let url = directory.appendingPathComponent("history.bin")
        let lockURL = directory.appendingPathComponent("history.lock")
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        let temporary = url.appendingPathExtension("tmp")
        do {
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: temporary, to: url)
        } catch {
            // 기록 실패가 메뉴바 갱신을 멈추게 하지 않는다.
        }
    }
}

enum HistoryCodec {
    private static let magic = Data("MTR1".utf8)

    static func encode(one: [HistorySample], five: [HistorySample]) -> Data {
        var data = Data()
        data.append(magic)
        data.append(uint16: 1)
        data.append(uint16: UInt16(min(one.count, Int(UInt16.max))))
        data.append(uint16: UInt16(min(five.count, Int(UInt16.max))))
        data.append(uint16: 0)
        for sample in one { data.append(record: sample) }
        for sample in five { data.append(record: sample) }
        return data
    }

    static func decode(_ data: Data) -> (one: [HistorySample], five: [HistorySample])? {
        guard data.count >= 12, data.prefix(4) == magic else { return nil }
        let version = data.uint16(at: 4)
        guard version == 1 else { return nil }
        let oneCount = Int(data.uint16(at: 6))
        let fiveCount = Int(data.uint16(at: 8))
        let recordSize = 44
        let needed = 12 + (oneCount + fiveCount) * recordSize
        guard data.count >= needed else { return nil }
        var offset = 12
        var one: [HistorySample] = []
        var five: [HistorySample] = []
        one.reserveCapacity(oneCount)
        five.reserveCapacity(fiveCount)
        for _ in 0..<oneCount {
            guard let sample = data.record(at: offset) else { return nil }
            one.append(sample)
            offset += recordSize
        }
        for _ in 0..<fiveCount {
            guard let sample = data.record(at: offset) else { return nil }
            five.append(sample)
            offset += recordSize
        }
        return (one, five)
    }
}

private extension Data {
    mutating func append(uint16 value: UInt16) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func append(uint64 value: UInt64) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func append(int64 value: Int64) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func append(record sample: HistorySample) {
        append(int64: Int64(sample.timestamp.timeIntervalSince1970 * 1000))
        append(uint64: sample.usedBytes)
        append(uint64: sample.totalBytes)
        append(uint64: sample.swapUsed)
        append(uint64: sample.swapTotal)
        if let cpu = sample.cpuPercent {
            let centi = UInt16(Swift.min(Swift.max(Int((cpu * 100).rounded()), 0), Int(UInt16.max)))
            append(uint16: centi)
            append(UInt8(1))
        } else {
            append(uint16: 0)
            append(UInt8(0))
        }
        switch sample.pressure {
        case .normal: append(UInt8(0))
        case .warning: append(UInt8(1))
        case .urgent: append(UInt8(2))
        }
    }

    func uint16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func record(at offset: Int) -> HistorySample? {
        guard offset + 44 <= count else { return nil }
        let timestamp = Date(timeIntervalSince1970: Double(int64(at: offset)) / 1000)
        let used = uint64(at: offset + 8)
        let total = uint64(at: offset + 16)
        let swapUsed = uint64(at: offset + 24)
        let swapTotal = uint64(at: offset + 32)
        let cpuCenti = uint16(at: offset + 40)
        let flags = self[offset + 42]
        let pressureByte = self[offset + 43]
        let cpu: Double? = flags == 0 ? nil : Double(cpuCenti) / 100
        let pressure: MemoryPressure
        switch pressureByte {
        case 1: pressure = .warning
        case 2: pressure = .urgent
        default: pressure = .normal
        }
        return HistorySample(
            timestamp: timestamp,
            usedBytes: used,
            totalBytes: total,
            swapUsed: swapUsed,
            swapTotal: swapTotal,
            cpuPercent: cpu,
            pressure: pressure
        )
    }

    func uint64(at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(self[offset + index]) << (index * 8)
        }
        return value
    }

    func int64(at offset: Int) -> Int64 {
        Int64(bitPattern: uint64(at: offset))
    }
}
