import Darwin
import Foundation

public enum HostSampler {
    public static func memoryReading() -> (components: MemoryComponents, totalBytes: UInt64)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return nil
        }

        let components = MemoryMath.components(
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wirePages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            pageSize: UInt64(pageSize)
        )

        var total = UInt64(0)
        var size = MemoryLayout<UInt64>.stride
        guard sysctlbyname("hw.memsize", &total, &size, nil, 0) == 0, total > 0 else {
            return nil
        }
        return (components, total)
    }

    public static func swapUsage() -> (used: UInt64, total: UInt64)? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
        return (UInt64(swap.xsu_used), UInt64(swap.xsu_total))
    }

    public static func pressure() -> MemoryPressure {
        var level = UInt32(0)
        var size = MemoryLayout<UInt32>.stride
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return .normal
        }
        switch level {
        case 2: return .warning
        case 4, 8: return .urgent
        default: return .normal
        }
    }

    public static func cpuTicks() -> CPUTicks? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &load) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(
            user: UInt64(load.cpu_ticks.0),
            system: UInt64(load.cpu_ticks.1),
            idle: UInt64(load.cpu_ticks.2),
            nice: UInt64(load.cpu_ticks.3)
        )
    }

    public static func logicalCPUCount() -> Int {
        var count = Int32(0)
        var size = MemoryLayout<Int32>.stride
        guard sysctlbyname("hw.logicalcpu", &count, &size, nil, 0) == 0, count > 0 else {
            return 1
        }
        return Int(count)
    }

    public static func snapshot(previousCPU: CPUTicks?) -> HostSnapshot? {
        guard let reading = memoryReading() else { return nil }
        let ticks = cpuTicks()
        let cpu = previousCPU.flatMap { ticks?.percent(since: $0) }
        let swap = swapUsage() ?? (used: 0, total: 0)
        let components = reading.components
        return HostSnapshot(
            capturedAt: Date(),
            appBytes: components.appBytes,
            wiredBytes: components.wiredBytes,
            compressedBytes: components.compressedBytes,
            usedBytes: components.usedBytes,
            totalBytes: reading.totalBytes,
            percent: MemoryMath.percent(used: components.usedBytes, total: reading.totalBytes),
            pressure: pressure(),
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            cpuPercent: cpu,
            cpuTicks: ticks
        )
    }
}

public struct HostSnapshot: Equatable, Sendable {
    public var capturedAt: Date
    public var appBytes: UInt64
    public var wiredBytes: UInt64
    public var compressedBytes: UInt64
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public var percent: Int
    public var pressure: MemoryPressure
    public var swapUsedBytes: UInt64
    public var swapTotalBytes: UInt64
    public var cpuPercent: Double?
    /// 다음 샘플의 CPU 차이 계산용. JSON에는 넣지 않는다.
    public var cpuTicks: CPUTicks?

    public init(
        capturedAt: Date,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        usedBytes: UInt64,
        totalBytes: UInt64,
        percent: Int,
        pressure: MemoryPressure,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        cpuPercent: Double?,
        cpuTicks: CPUTicks? = nil
    ) {
        self.capturedAt = capturedAt
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.percent = percent
        self.pressure = pressure
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.cpuPercent = cpuPercent
        self.cpuTicks = cpuTicks
    }
}
