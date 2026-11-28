import Darwin
import Foundation

public enum AccountName {
    public static func display(uid: UInt32) -> String {
        var pwd = passwd()
        let length = 16 * 1024
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: length)
        defer { buffer.deallocate() }
        var result: UnsafeMutablePointer<passwd>?
        let status = getpwuid_r(uid, &pwd, buffer, length, &result)
        if status == 0, let name = result?.pointee.pw_name {
            let text = String(cString: name)
            if !text.isEmpty { return text }
        }
        return String(uid)
    }
}

public enum ProcessSignalResult: Equatable, Sendable {
    case sent
    case rejected
    case failed(String)
}

public enum ProcessSignal {
    public static func send(pid: Int32, signal: Int32) -> ProcessSignalResult {
        guard pid > 1, signal == SIGTERM || signal == SIGKILL else { return .rejected }
        if Darwin.kill(pid, signal) == 0 { return .sent }
        switch errno {
        case ESRCH:
            return .failed("The process is already gone.")
        case EPERM:
            return .failed("You don't have permission to quit this process.")
        default:
            return .failed("Couldn't send the quit signal.")
        }
    }
}
