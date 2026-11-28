import Darwin
import Foundation

public enum ProcessCollector {
    public static func sample() -> [ProcessSample] {
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.size + 8)
        let written = pids.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return 0 }
            return proc_listpids(UInt32(PROC_ALL_PIDS), 0, base, Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        let count = max(0, Int(written) / MemoryLayout<pid_t>.size)
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let numer = UInt64(timebase.numer)
        let denom = UInt64(max(timebase.denom, 1))
        var seen = Set<pid_t>()
        var samples: [ProcessSample] = []
        samples.reserveCapacity(count)
        for pid in pids.prefix(count) where seen.insert(pid).inserted {
            samples.append(read(pid: pid, numer: numer, denom: denom))
        }
        return samples
    }

    private static func read(pid: pid_t, numer: UInt64, denom: UInt64) -> ProcessSample {
        var nameBuffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        let name = String(cString: nameBuffer)

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        let path = pathLength > 0 ? String(cString: pathBuffer) : (ProcessArguments.executablePath(pid: pid) ?? "")

        var bsd = proc_bsdinfo()
        let bsdSize = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.stride))
        let ppid: Int32 = bsdSize > 0 ? Int32(bsd.pbi_ppid) : 0
        let uid: UInt32 = bsdSize > 0 ? bsd.pbi_uid : 0
        let startedAt: Date? = bsdSize > 0 && bsd.pbi_start_tvsec > 0
            ? Date(timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec) + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000)
            : nil

        var usage = rusage_info_v4()
        let usageResult = withUnsafeMutablePointer(to: &usage) { pointer -> Int32 in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        let footprint: UInt64? = usageResult == 0 ? usage.ri_phys_footprint : nil
        // ri_user_time / ri_system_time 은 이 OS에서 mach absolute time 이다.
        let cpuNanos: UInt64? = usageResult == 0
            ? (usage.ri_user_time &+ usage.ri_system_time) * numer / denom
            : nil
        return ProcessSample(
            pid: pid,
            ppid: ppid,
            uid: uid,
            name: name,
            path: path,
            footprint: footprint,
            cpuNanos: cpuNanos,
            startedAt: startedAt
        )
    }
}
