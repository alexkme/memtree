import Darwin
import Foundation
import IOKit.pwr_mgt

/// One read of a single process for the process info window.
/// Values the system does not expose for this process stay nil.
public struct ProcessInspection: Equatable, Sendable {
    public var pid: Int32
    public var exists = false
    public var name = ""
    /// 원래 실행 파일 이름. 창 부제목으로 보여 준다.
    public var subtitle: String?
    public var path = ""
    /// argv without the environment. nil when this process cannot be read.
    public var arguments: [String]?
    public var ppid: Int32 = 0
    public var parentName = ""
    public var pgid: Int32 = 0
    public var groupName = ""
    public var uid: UInt32?
    public var cpuNanos: UInt64?
    public var footprint: UInt64?
    public var residentSize: UInt64?
    public var virtualSize: UInt64?
    public var sharedSize: UInt64?
    public var privateSize: UInt64?
    public var threads: Int?
    public var contextSwitches: Int?
    public var faults: Int?
    public var pageIns: Int?
    public var machMessagesIn: Int?
    public var machMessagesOut: Int?
    public var machSyscalls: Int?
    public var unixSyscalls: Int?
    public var assertions: Int?
    /// Working directory, parents, responsible app, launchd, tty, and listening ports.
    /// Nil until an origin read has been attached. Not a process-list column.
    public var origin: ProcessOrigin?

    public init(pid: Int32) {
        self.pid = pid
    }
}

public enum ProcessInspector {
    /// Reads one process. `includeRegions` walks the VM regions for shared and
    /// private sizes, which costs more, so callers ask for it only when shown.
    public static func inspect(pid: Int32, includeRegions: Bool = false) -> ProcessInspection {
        var result = ProcessInspection(pid: pid)
        guard pid > 0 else { return result }
        var bsd = proc_bsdinfo()
        let bsdSize = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.stride))
        let path = executablePath(pid)
        result.exists = bsdSize > 0 || !path.isEmpty
        guard result.exists else { return result }
        result.path = path
        result.arguments = ProcessArguments.argv(pid: pid)
        result.name = processName(pid)
        if bsdSize > 0 {
            result.ppid = Int32(bsd.pbi_ppid)
            result.pgid = Int32(bsd.pbi_pgid)
            result.uid = bsd.pbi_uid
            if result.name.isEmpty {
                result.name = string(fromTuple: bsd.pbi_name)
            }
            if result.name.isEmpty {
                result.name = string(fromTuple: bsd.pbi_comm)
            }
        }
        if result.name.isEmpty {
            result.name = (path as NSString).lastPathComponent
        }
        if result.ppid > 0 {
            result.parentName = processName(result.ppid)
        }
        let startedAt: Date? = bsdSize > 0 && bsd.pbi_start_tvsec > 0
            ? Date(timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec) + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000)
            : nil
        if let presentation = ProcessNaming.presentation(
            pid: pid,
            ppid: result.ppid,
            executablePath: result.path,
            startedAt: startedAt,
            parentPath: nil,
            parentName: result.parentName.isEmpty ? nil : result.parentName
        ) {
            result.name = presentation.displayName
            result.subtitle = presentation.subtitle
        }
        if result.pgid > 0 {
            result.groupName = result.pgid == pid ? result.name : processName(result.pgid)
        }

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let numer = UInt64(timebase.numer)
        let denom = UInt64(max(timebase.denom, 1))

        var usage = rusage_info_v4()
        let usageResult = withUnsafeMutablePointer(to: &usage) { pointer -> Int32 in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        if usageResult == 0 {
            result.footprint = usage.ri_phys_footprint
            result.residentSize = usage.ri_resident_size
            // ri_user_time / ri_system_time are mach absolute time on this OS.
            result.cpuNanos = (usage.ri_user_time &+ usage.ri_system_time) &* numer / denom
            result.pageIns = Int(clamping: usage.ri_pageins)
        }

        var task = proc_taskinfo()
        let taskBytes = Int32(MemoryLayout<proc_taskinfo>.stride)
        if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskBytes) == taskBytes {
            result.virtualSize = task.pti_virtual_size
            if result.residentSize == nil { result.residentSize = task.pti_resident_size }
            result.threads = Int(task.pti_threadnum)
            result.contextSwitches = Int(task.pti_csw)
            result.faults = Int(task.pti_faults)
            if result.pageIns == nil { result.pageIns = Int(task.pti_pageins) }
            result.machMessagesIn = Int(task.pti_messages_received)
            result.machMessagesOut = Int(task.pti_messages_sent)
            result.machSyscalls = Int(task.pti_syscalls_mach)
            result.unixSyscalls = Int(task.pti_syscalls_unix)
            if result.cpuNanos == nil {
                result.cpuNanos = (task.pti_total_user &+ task.pti_total_system) &* numer / denom
            }
        }

        if includeRegions, let totals = regionTotals(pid: pid) {
            result.sharedSize = totals.shared
            result.privateSize = totals.private
        }
        return result
    }

    /// Resident shared and private bytes summed over the VM regions.
    public static func regionTotals(pid: Int32, limit: Int = 100_000) -> (shared: UInt64, private: UInt64)? {
        let page = UInt64(max(sysconf(Int32(_SC_PAGESIZE)), 4096))
        let size = Int32(MemoryLayout<proc_regioninfo>.stride)
        var info = proc_regioninfo()
        var address: UInt64 = 0
        var shared: UInt64 = 0
        var privateBytes: UInt64 = 0
        var count = 0
        while count < limit {
            let read = proc_pidinfo(pid, PROC_PIDREGIONINFO, address, &info, size)
            guard read == size else { break }
            privateBytes &+= UInt64(info.pri_private_pages_resident) &* page
            shared &+= UInt64(info.pri_shared_pages_resident) &* page
            let next = info.pri_address &+ info.pri_size
            guard next > address else { break }
            address = next
            count += 1
        }
        return count > 0 ? (shared, privateBytes) : nil
    }

    /// Open files and sockets. nil when the process cannot be read.
    public static func openFiles(pid: Int32) -> [OpenFileEntry]? {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let written = fds.withUnsafeMutableBufferPointer { buffer -> Int32 in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count * stride))
        }
        guard written > 0 else { return nil }
        return fds.prefix(Int(written) / stride).map { describe(pid: pid, fd: $0) }
    }

    public static func processName(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return decode(buffer)
    }

    private static func executablePath(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return ProcessArguments.executablePath(pid: pid) ?? "" }
        return decode(buffer)
    }

    private static func describe(pid: Int32, fd: proc_fdinfo) -> OpenFileEntry {
        let number = fd.proc_fd
        switch Int32(fd.proc_fdtype) {
        case 1: // PROX_FDTYPE_VNODE
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.stride)
            if proc_pidfdinfo(pid, number, PROC_PIDFDVNODEPATHINFO, &info, size) > 0 {
                let path = string(fromTuple: info.pvip.vip_path)
                if !path.isEmpty { return OpenFileEntry(fd: number, kind: .file, text: path) }
            }
            return OpenFileEntry(fd: number, kind: .file, text: "file")
        case 2: // PROX_FDTYPE_SOCKET
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.stride)
            guard proc_pidfdinfo(pid, number, PROC_PIDFDSOCKETINFO, &info, size) > 0 else {
                return OpenFileEntry(fd: number, kind: .socket, text: "socket")
            }
            return OpenFileEntry(fd: number, kind: .socket, text: socketText(info.psi))
        case 3: return OpenFileEntry(fd: number, kind: .other, text: "semaphore")
        case 4: return OpenFileEntry(fd: number, kind: .other, text: "shared memory")
        case 5: return OpenFileEntry(fd: number, kind: .other, text: "kqueue")
        case 6: return OpenFileEntry(fd: number, kind: .other, text: "pipe")
        case 7: return OpenFileEntry(fd: number, kind: .other, text: "fsevents")
        case 9: return OpenFileEntry(fd: number, kind: .other, text: "netpolicy")
        case 10: return OpenFileEntry(fd: number, kind: .other, text: "channel")
        case 11: return OpenFileEntry(fd: number, kind: .other, text: "nexus")
        default: return OpenFileEntry(fd: number, kind: .other, text: "type \(fd.proc_fdtype)")
        }
    }

    private static func socketText(_ socket: socket_info) -> String {
        switch Int(socket.soi_kind) {
        case 2: // SOCKINFO_TCP
            let tcp = socket.soi_proto.pri_tcp
            return inetText("TCP", tcp.tcpsi_ini) + " (" + OpenFileFormat.tcpState(tcp.tcpsi_state) + ")"
        case 1: // SOCKINFO_IN
            let proto = socket.soi_protocol == IPPROTO_UDP ? "UDP" : "IP"
            return inetText(proto, socket.soi_proto.pri_in)
        case 3: // SOCKINFO_UN
            let unix = socket.soi_proto.pri_un
            var text = "unix"
            let path = string(fromTuple: unix.unsi_addr.ua_sun.sun_path)
            if !path.isEmpty { text += " " + path }
            if unix.unsi_conn_so != 0 { text += " ->" + OpenFileFormat.hex(unix.unsi_conn_so) }
            return text
        default:
            return "socket ->" + OpenFileFormat.hex(socket.soi_so)
        }
    }

    private static func inetText(_ proto: String, _ info: in_sockinfo) -> String {
        let isV6 = info.insi_vflag & 0x2 != 0 && info.insi_vflag & 0x1 == 0
        let local = OpenFileFormat.endpoint(
            host: host(info.insi_laddr.ina_46.i46a_addr4, info.insi_laddr.ina_6, isV6: isV6),
            port: OpenFileFormat.port(networkOrder: info.insi_lport)
        )
        var text = "\(proto) \(local)"
        let remotePort = OpenFileFormat.port(networkOrder: info.insi_fport)
        if remotePort != 0 {
            text += "->" + OpenFileFormat.endpoint(
                host: host(info.insi_faddr.ina_46.i46a_addr4, info.insi_faddr.ina_6, isV6: isV6),
                port: remotePort
            )
        }
        return text
    }

    private static func host(_ v4: in_addr, _ v6: in6_addr, isV6: Bool) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN) + 1)
        if isV6 {
            var address = v6
            inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count))
        } else {
            var address = v4
            inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count))
        }
        let text = decode(buffer)
        return text == "0.0.0.0" || text == "::" ? "*" : text
    }

    private static func decode(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func string<T>(fromTuple value: T) -> String {
        withUnsafeBytes(of: value) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

public struct OpenFileEntry: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case file
        case socket
        case other
    }

    public var fd: Int32
    public var kind: Kind
    public var text: String

    public init(fd: Int32, kind: Kind, text: String) {
        self.fd = fd
        self.kind = kind
        self.text = text
    }
}

public enum OpenFileFormat {
    private static let tcpStates = [
        "CLOSED", "LISTEN", "SYN_SENT", "SYN_RECEIVED", "ESTABLISHED", "CLOSE_WAIT",
        "FIN_WAIT_1", "CLOSING", "LAST_ACK", "FIN_WAIT_2", "TIME_WAIT"
    ]

    public static func tcpState(_ state: Int32) -> String {
        tcpStates.indices.contains(Int(state)) ? tcpStates[Int(state)] : "state=\(state)"
    }

    /// in_sockinfo keeps ports in network byte order inside an int.
    public static func port(networkOrder value: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: value))
    }

    public static func endpoint(host: String, port: UInt16) -> String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    public static func hex(_ value: UInt64) -> String {
        "0x" + String(value, radix: 16)
    }

    public static func line(_ entry: OpenFileEntry) -> String {
        let number = String(entry.fd)
        let padded = String(repeating: " ", count: max(0, 5 - number.count)) + number
        return "\(padded)  \(entry.text)"
    }
}

public enum ProcessInspectorFormat {
    public static let unavailable = "—"

    /// Activity Monitor style CPU time: m:ss.xx, or h:mm:ss.xx after an hour.
    public static func cpuTime(nanos: UInt64?) -> String {
        guard let nanos else { return unavailable }
        let centis = nanos / 10_000_000
        let hundredths = Int(centis % 100)
        let seconds = Int(centis / 100)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%02d", hours, minutes, secs, hundredths)
        }
        return String(format: "%d:%02d.%02d", minutes, secs, hundredths)
    }

    /// Whole-number count with thousands separators, or a dash when unknown.
    public static func count(_ value: Int?) -> String {
        guard let value else { return unavailable }
        let digits = String(value.magnitude)
        var grouped = ""
        for (index, character) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { grouped.append(",") }
            grouped.append(character)
        }
        return value < 0 ? "-" + grouped : grouped
    }

    public static func bytes(_ value: UInt64?) -> String {
        guard let value else { return unavailable }
        return ByteFormat.string(value)
    }

    /// Percent of one core, like Activity Monitor (can exceed 100).
    public static func cpuPercent(previousNanos: UInt64, currentNanos: UInt64, elapsedSeconds: Double) -> Double? {
        guard elapsedSeconds > 0, currentNanos >= previousNanos else { return nil }
        return Double(currentNanos - previousNanos) / 1_000_000_000 / elapsedSeconds * 100
    }

    public static func percent(_ value: Double?) -> String {
        guard let value else { return unavailable }
        return String(format: "%.1f", value)
    }
}

public enum PowerAssertions {
    /// Number of power assertions the process holds, or nil when the system
    /// does not answer.
    public static func count(pid: Int32) -> Int? {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == 0,
              let dictionary = unmanaged?.takeRetainedValue() as? [NSNumber: Any] else { return nil }
        return (dictionary[NSNumber(value: pid)] as? [Any])?.count ?? 0
    }
}
