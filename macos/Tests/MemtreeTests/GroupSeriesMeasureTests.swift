import CoreGraphics
import Darwin
import XCTest
@testable import MemtreeCore

/// Budget measurement for the group series. Skipped unless `MEMTREE_MEASURE=1`.
/// It samples processes in this test process and does not write `groups.bin` or talk to the menu bar app.
final class GroupSeriesMeasureTests: XCTestCase {
    func testBudgetWhenEnabled() throws {
        guard ProcessInfo.processInfo.environment["MEMTREE_MEASURE"] == "1" else {
            throw XCTSkip("Set MEMTREE_MEASURE=1 to measure the group-series budget.")
        }
        let seconds = Int(ProcessInfo.processInfo.environment["MEMTREE_MEASURE_SECONDS"] ?? "") ?? 600
        let report = measure(idleSeconds: max(seconds, 0))
        print(report.text)
        XCTAssertGreaterThan(report.processes, 0)
        XCTAssertFalse(report.text.isEmpty)
    }

    private struct Rung {
        var name: String
        var config: GroupSelectConfig
        var retention: GroupRetention
        var interval: Int
        var memoryOnly: Bool
    }

    private struct Scan {
        var processes = 0
        var groups = 0
        var wallP50 = 0.0
        var wallP95 = 0.0
        var wallMax = 0.0
        var cpuMeanMs = 0.0
        var cpuP95Ms = 0.0
    }

    private struct Report {
        var text: String
        var processes: Int
    }

    private func measure(idleSeconds: Int) -> Report {
        let scan = timeScans(count: 40)
        let host = timeHostSamples(count: 40)
        let liveAtStart = menuBarApp()
        let windowOpen = liveAtStart.map { hasOnScreenWindow($0.pid) } ?? false
        let duty = idleSeconds >= 60 ? runDutyCycle(seconds: idleSeconds) : nil
        let liveAtEnd = menuBarApp()
        let history = hostHistoryBytes()
        let liveCPU = closedWindowCPU(start: liveAtStart, end: liveAtEnd, windowOpen: windowOpen, wallSeconds: duty?.seconds ?? 0)
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        var lines = [
            "GROUP_SERIES_MEASURE",
            "build=\(build)",
            "scans=40",
            "warmup_excluded=1",
            "logical_cpus=\(HostSampler.logicalCPUCount())",
            "processes=\(scan.processes)",
            "groups=\(scan.groups)",
            "wall_p50_ms=\(format(scan.wallP50))",
            "wall_p95_ms=\(format(scan.wallP95))",
            "wall_max_ms=\(format(scan.wallMax))",
            "thread_cpu_mean_ms=\(format(scan.cpuMeanMs))",
            "thread_cpu_p95_ms=\(format(scan.cpuP95Ms))",
            "host_sample_mean_ms=\(format(host.meanMs))",
            "host_sample_p95_ms=\(format(host.p95Ms))",
            "history_bin_bytes=\(history)",
            "duty_window_s=\(duty.map { format($0.seconds) } ?? "0")",
            "duty_host_ms=\(duty.map { format($0.hostMs) } ?? "0")",
            "duty_scan_ms=\(duty.map { format($0.scanMs) } ?? "0")",
            "duty_cpu_percent_1m=\(duty.map { format($0.percent) } ?? "n/a")",
            "live_window=\(liveAtStart == nil ? "absent" : (windowOpen ? "open" : "closed"))",
            "live_footprint_bytes=\(liveAtEnd?.footprint.description ?? "unverified")",
            "live_cpu_percent=\(liveCPU.map(format) ?? "unverified")",
        ]
        let mb = UInt64(1) << 20
        let day = GroupSeriesCodec.dayMs
        let week = GroupSeriesCodec.weekMs
        let reduced = GroupSelectConfig(k: 20, kMax: 25, cpuUnion: 10, memoryFloor: 32 * mb, cpuFloor: 3)
        let noCPU = GroupSelectConfig(k: 20, kMax: 25, cpuUnion: 0, memoryFloor: 32 * mb, cpuFloor: 3)
        let small = GroupSelectConfig(k: 15, kMax: 15, cpuUnion: 0, memoryFloor: 32 * mb, cpuFloor: 3)
        let halfDay = GroupRetention(
            oneCapacity: 720,
            fiveCapacity: 2016,
            oneWindowMs: 12 * 60 * GroupSeriesCodec.minuteMs,
            fiveWindowMs: week
        )
        let fiveOnly = GroupRetention(oneCapacity: 0, fiveCapacity: 2016, oneWindowMs: 0, fiveWindowMs: week)
        let threeDay = GroupRetention(oneCapacity: 0, fiveCapacity: 864, oneWindowMs: 0, fiveWindowMs: 3 * day)
        let rungs = [
            Rung(name: "K30", config: .initial, retention: .initial, interval: 60, memoryOnly: false),
            Rung(name: "K20-floor32", config: reduced, retention: .initial, interval: 60, memoryOnly: false),
            Rung(name: "no-cpu-union", config: noCPU, retention: .initial, interval: 60, memoryOnly: false),
            Rung(name: "one-12h", config: noCPU, retention: halfDay, interval: 60, memoryOnly: false),
            Rung(name: "five-only", config: noCPU, retention: fiveOnly, interval: 300, memoryOnly: false),
            Rung(name: "five-K15", config: small, retention: fiveOnly, interval: 300, memoryOnly: false),
            Rung(name: "five-3d", config: small, retention: threeDay, interval: 300, memoryOnly: true),
        ]
        var chosen = "none"
        var fallback = "none"
        var budget = "fail"
        var previousMemory = false
        var previousCPU = false
        var previousP95 = false
        for rung in rungs {
            if rung.memoryOnly && !(previousMemory && !previousCPU && !previousP95) {
                continue
            }
            let entries = entriesPerSample(rung.config)
            let series = GroupSeriesFiles.sized(
                oneCount: max(rung.retention.oneCapacity, 0),
                fiveCount: max(rung.retention.fiveCapacity, 0),
                entriesPerSample: entries
            )
            let data = GroupSeriesCodec.encode(series) ?? Data()
            let resident = packedResident(data)
            let disk = data.count + history
            let scanCPU = scan.cpuMeanMs / Double(rung.interval * 1000) * 100
            let hostCPU = host.meanMs / 8_000 * 100
            var totalCPU = hostCPU + scanCPU
            if rung.interval == 60, let duty {
                totalCPU = max(totalCPU, duty.percent)
            }
            if let liveCPU, !windowOpen {
                totalCPU = max(totalCPU, liveCPU + scanCPU)
            }
            let residentPass = data.count <= 3 * 1024 * 1024 && resident <= 3 * 1024 * 1024
            let diskPass = disk < 8 * 1024 * 1024
            let p95Pass = scan.wallP95 <= 200
            let cpuPass = totalCPU < 0.1
            let appKnown = liveAtEnd != nil && !windowOpen
            let appPass = appKnown ? (liveAtEnd!.footprint + UInt64(resident)) < 20 * 1024 * 1024 : true
            let memoryFail = !residentPass || !diskPass || (appKnown && !appPass)
            lines.append("rung=\(rung.name) interval_s=\(rung.interval) entries=\(entries) one=\(max(rung.retention.oneCapacity, 0)) five=\(rung.retention.fiveCapacity)")
            lines.append("groups_bin_bytes=\(data.count)")
            lines.append("packed_resident_bytes=\(resident)")
            lines.append("disk_bytes=\(disk)")
            lines.append("scan_cpu_percent=\(format(scanCPU))")
            lines.append("host_cpu_percent=\(format(hostCPU))")
            lines.append("total_cpu_percent=\(format(totalCPU))")
            lines.append("gate_resident=\(residentPass ? "pass" : "fail")")
            lines.append("gate_disk=\(diskPass ? "pass" : "fail")")
            lines.append("gate_p95=\(p95Pass ? "pass" : "fail")")
            lines.append("gate_cpu=\(cpuPass ? "pass" : "fail")")
            lines.append("gate_app=\(appKnown ? (appPass ? "pass" : "fail") : "unverified")")
            previousMemory = memoryFail
            previousCPU = !cpuPass
            previousP95 = !p95Pass
            let passed = residentPass && diskPass && p95Pass && cpuPass && appPass
            chosen = rung.name
            fallback = rung.name == "K30" ? "none" : rung.name
            budget = passed ? "pass" : "fail"
            if passed {
                break
            }
        }
        lines.append("chosen=\(chosen)")
        lines.append("fallback=\(fallback)")
        lines.append("budget=\(budget)")
        return Report(text: lines.joined(separator: "\n"), processes: scan.processes)
    }

    private func entriesPerSample(_ config: GroupSelectConfig) -> Int {
        let room = max(0, config.kMax - config.k)
        let extra = config.cpuUnion > 0 ? min(config.cpuUnion, room) : 0
        return min(max(config.k, 0) + extra, 64)
    }

    private func timeScans(count: Int) -> Scan {
        var previous: ProcessCPUBaseline?
        _ = timedScan(previous: nil)
        var walls: [Double] = []
        var cpus: [Double] = []
        var processes = 0
        var groups = 0
        for _ in 0..<count {
            let sample = timedScan(previous: previous)
            previous = sample.baseline
            walls.append(sample.wallMs)
            cpus.append(sample.cpuMs)
            processes = sample.processes
            groups = sample.groups
        }
        let mean = cpus.reduce(0, +) / Double(max(cpus.count, 1))
        return Scan(
            processes: processes,
            groups: groups,
            wallP50: percentile(walls, 0.50),
            wallP95: percentile(walls, 0.95),
            wallMax: percentile(walls, 1),
            cpuMeanMs: mean,
            cpuP95Ms: percentile(cpus, 0.95)
        )
    }

    private struct TimedScan {
        var wallMs: Double
        var cpuMs: Double
        var processes: Int
        var groups: Int
        var baseline: ProcessCPUBaseline
    }

    private func timedScan(previous: ProcessCPUBaseline?) -> TimedScan {
        let cpuBefore = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let wallBefore = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let snapshot = ProcessSnapshotter.capture(previous: previous, waitIfNeeded: false)
        let observations = snapshot.groups.map {
            GroupObservation(id: $0.id, name: $0.name, memoryBytes: $0.footprint, cpuPercent: $0.cpuPercent)
        }
        let selected = GroupSeriesCodec.select(observations, config: .initial)
        precondition(selected.count <= observations.count)
        let wallAfter = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let cpuAfter = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let processes = snapshot.groups.reduce(0) { $0 + $1.childCount }
        return TimedScan(
            wallMs: Double(wallAfter &- wallBefore) / 1_000_000,
            cpuMs: Double(cpuAfter &- cpuBefore) / 1_000_000,
            processes: processes,
            groups: snapshot.groups.count,
            baseline: snapshot.baseline
        )
    }

    private struct HostTiming {
        var meanMs: Double
        var p95Ms: Double
    }

    private func timeHostSamples(count: Int) -> HostTiming {
        var previous: CPUTicks?
        var samples: [Double] = []
        samples.reserveCapacity(count)
        for _ in 0..<count {
            let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let snapshot = HostSampler.snapshot(previousCPU: previous)
            let after = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            previous = snapshot?.cpuTicks
            samples.append(Double(after &- before) / 1_000_000)
        }
        let mean = samples.reduce(0, +) / Double(max(samples.count, 1))
        return HostTiming(meanMs: mean, p95Ms: percentile(samples, 0.95))
    }

    private struct Duty {
        var seconds: Double
        var hostMs: Double
        var scanMs: Double
        var percent: Double
    }

    /// Host sample every 8s and one group scan per minute, for `seconds`.
    /// This is the menu-bar idle tick plus the series collection, in this process.
    private func runDutyCycle(seconds: Int) -> Duty {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let deadline = start &+ UInt64(seconds) * 1_000_000_000
        var nextHost = start
        var nextScan = start
        var hostMs = 0.0
        var scanMs = 0.0
        var previousHost: CPUTicks?
        var previousScan: ProcessCPUBaseline?
        while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline {
            let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            if now >= nextScan {
                let sample = timedScan(previous: previousScan)
                previousScan = sample.baseline
                scanMs += sample.cpuMs
                nextScan = now &+ 60_000_000_000
            } else if now >= nextHost {
                let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                let snapshot = HostSampler.snapshot(previousCPU: previousHost)
                let after = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                previousHost = snapshot?.cpuTicks
                hostMs += Double(after &- before) / 1_000_000
                nextHost = now &+ 8_000_000_000
            } else {
                let wake = min(nextHost, min(nextScan, deadline))
                let delay = wake > now ? Double(wake &- now) / 1_000_000_000 : 0
                if delay > 0 {
                    Thread.sleep(forTimeInterval: min(delay, 1))
                }
            }
        }
        let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- start) / 1_000_000_000
        let percent = elapsed > 0 ? (hostMs + scanMs) / 1_000 / elapsed * 100 : 0
        return Duty(seconds: elapsed, hostMs: hostMs, scanMs: scanMs, percent: percent)
    }

    private func hasOnScreenWindow(_ pid: pid_t) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains { ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) }
    }

    private func closedWindowCPU(start: LiveApp?, end: LiveApp?, windowOpen: Bool, wallSeconds: Double) -> Double? {
        guard !windowOpen, wallSeconds >= 30, let start, let end, start.pid == end.pid else { return nil }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let delta = end.cpuTicks >= start.cpuTicks ? end.cpuTicks &- start.cpuTicks : 0
        let nanos = delta * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
        return Double(nanos) / 1_000_000_000 / wallSeconds * 100
    }

    private struct LiveApp {
        var pid: pid_t
        var footprint: UInt64
        var cpuTicks: UInt64
        var bundled: Bool
    }

    private func menuBarApp() -> LiveApp? {
        let selfPid = getpid()
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.size + 16)
        let written = pids.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return 0 }
            return proc_listpids(UInt32(PROC_ALL_PIDS), 0, base, Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        let count = max(0, Int(written) / MemoryLayout<pid_t>.size)
        var found: [LiveApp] = []
        for pid in pids.prefix(count) where pid > 0 && pid != selfPid {
            var name = [CChar](repeating: 0, count: 64)
            proc_name(pid, &name, UInt32(name.count))
            guard cString(name) == "memtree" else { continue }
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let pathLength = proc_pidpath(pid, &path, UInt32(path.count))
            let text = pathLength > 0 ? cString(path) : ""
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) { pointer -> Int32 in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }
            guard result == 0 else { continue }
            found.append(LiveApp(
                pid: pid,
                footprint: usage.ri_phys_footprint,
                cpuTicks: usage.ri_user_time &+ usage.ri_system_time,
                bundled: text.contains(".app/Contents/MacOS/")
            ))
        }
        return found.first { $0.bundled } ?? found.max { $0.footprint < $1.footprint }
    }

    private func packedResident(_ data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        let before = footprint()
        var address: vm_address_t = 0
        let size = vm_size_t(data.count)
        let allocated = vm_allocate(mach_task_self_, &address, size, VM_FLAGS_ANYWHERE)
        guard allocated == KERN_SUCCESS else { return data.count }
        data.withUnsafeBytes { source in
            if let base = source.baseAddress {
                memcpy(UnsafeMutableRawPointer(bitPattern: UInt(address)), base, data.count)
            }
        }
        let after = footprint()
        vm_deallocate(mach_task_self_, address, size)
        if after >= before {
            return Int(after - before)
        }
        return data.count
    }

    private func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }

    private func cString(_ bytes: [CChar]) -> String {
        let data = bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: data, as: UTF8.self)
    }

    private func hostHistoryBytes() -> Int {
        let sample = HistorySample(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            usedBytes: 1,
            totalBytes: 2,
            swapUsed: 0,
            swapTotal: 0,
            cpuPercent: 1,
            pressure: .normal
        )
        return HistoryCodec.encode(
            one: Array(repeating: sample, count: 1440),
            five: Array(repeating: sample, count: 2016)
        ).count
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = Int((p * Double(sorted.count)).rounded(.up)) - 1
        return sorted[min(max(index, 0), sorted.count - 1)]
    }

    private func format(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}
