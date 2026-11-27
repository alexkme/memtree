import Foundation

/// 활동 모니터의 "사용된 메모리" = 앱 메모리 + 와이어드 + 압축.
/// 앱 메모리 = (internal - purgeable) 페이지. 파일 캐시는 넣지 않는다.
public struct MemoryComponents: Equatable, Sendable {
    public var appBytes: UInt64
    public var wiredBytes: UInt64
    public var compressedBytes: UInt64

    public var usedBytes: UInt64 { appBytes &+ wiredBytes &+ compressedBytes }

    public init(appBytes: UInt64, wiredBytes: UInt64, compressedBytes: UInt64) {
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
    }
}

public enum MemoryMath {
    public static func components(
        internalPages: UInt64,
        purgeablePages: UInt64,
        wirePages: UInt64,
        compressorPages: UInt64,
        pageSize: UInt64
    ) -> MemoryComponents {
        let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        return MemoryComponents(
            appBytes: appPages &* pageSize,
            wiredBytes: wirePages &* pageSize,
            compressedBytes: compressorPages &* pageSize
        )
    }

    /// 0.5는 올림. 분모가 0이면 0. 표시용으로 100을 넘기지 않는다.
    public static func percent(used: UInt64, total: UInt64) -> Int {
        guard total > 0 else { return 0 }
        let rounded = (used &* 100 &+ total / 2) / total
        return Int(min(rounded, 100))
    }
}

public enum MemoryPressure: String, Codable, Sendable, Equatable {
    case normal
    case warning
    case urgent

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Warning"
        case .urgent: return "Urgent"
        }
    }

    public var rank: Int {
        switch self {
        case .normal: return 0
        case .warning: return 1
        case .urgent: return 2
        }
    }
}

public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public var busy: UInt64 { user &+ system &+ nice }
    public var total: UInt64 { busy &+ idle }

    /// 모든 논리 코어를 100%로 보는 사용률.
    public func percent(since previous: CPUTicks) -> Double? {
        let deltaTotal = total &- previous.total
        guard deltaTotal > 0 else { return nil }
        let deltaBusy = busy &- previous.busy
        return Double(deltaBusy) / Double(deltaTotal) * 100
    }
}
