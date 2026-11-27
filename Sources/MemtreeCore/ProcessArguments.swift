import Darwin
import Foundation

public enum ProcessArguments {
    /// 프로세스의 argv. 환경 변수는 넣지 않는다. 권한이 없거나 프로세스가 없으면 nil.
    public static func argv(pid: Int32) -> [String]? {
        guard let bytes = load(pid: pid) else { return nil }
        return argv(parsing: bytes)
    }

    /// `proc_pidpath`가 비는 프로세스의 실행 파일 경로. 인자 블록 맨 앞에 있다.
    public static func executablePath(pid: Int32) -> String? {
        guard let bytes = load(pid: pid) else { return nil }
        return executablePath(parsing: bytes)
    }

    static func executablePath(parsing bytes: some Sequence<UInt8>) -> String? {
        let data = Array(bytes)
        guard data.count > MemoryLayout<Int32>.size else { return nil }
        var index = MemoryLayout<Int32>.size
        let start = index
        while index < data.count, data[index] != 0 { index += 1 }
        guard index > start else { return nil }
        let path = String(decoding: data[start..<index], as: UTF8.self)
        guard path.hasPrefix("/") else { return nil }
        return path
    }

    private static func load(pid: Int32) -> [UInt8]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }
        let capped = min(size, 1_048_576)
        var buffer = [UInt8](repeating: 0, count: capped)
        var readSize = capped
        let status = buffer.withUnsafeMutableBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return -1 }
            return sysctl(&mib, u_int(mib.count), base, &readSize, nil, 0)
        }
        guard status == 0, readSize > MemoryLayout<Int32>.size else { return nil }
        return Array(buffer.prefix(readSize))
    }

    static func argv(parsing bytes: some Sequence<UInt8>) -> [String]? {
        let data = Array(bytes)
        guard data.count >= MemoryLayout<Int32>.size else { return nil }
        let argc = Int(data[0]) | (Int(data[1]) << 8) | (Int(data[2]) << 16) | (Int(data[3]) << 24)
        guard argc >= 0, argc <= 4096 else { return nil }
        var index = MemoryLayout<Int32>.size
        while index < data.count, data[index] != 0 { index += 1 }
        while index < data.count, data[index] == 0 { index += 1 }
        var arguments: [String] = []
        arguments.reserveCapacity(argc)
        for _ in 0..<argc {
            guard index < data.count else { break }
            let start = index
            while index < data.count, data[index] != 0 { index += 1 }
            arguments.append(String(decoding: data[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }

    /// 경로 열과 겹치는 argv[0]은 빼고, 나머지 인자를 한 줄로 만든다.
    public static func display(_ argv: [String]?) -> String {
        guard let argv else { return "Unknown" }
        let rest = argv.dropFirst()
        if rest.isEmpty { return "—" }
        return rest.map(word).joined(separator: " ")
    }

    private static func word(_ value: String) -> String {
        guard value.contains(where: { $0.isWhitespace }) || value.isEmpty else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\\\""))\""
    }
}
