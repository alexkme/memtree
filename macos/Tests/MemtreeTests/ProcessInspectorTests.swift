import Darwin
import XCTest
@testable import MemtreeCore

final class ProcessInspectorTests: XCTestCase {
    func testInspectCurrentProcess() {
        let pid = getpid()
        let info = ProcessInspector.inspect(pid: pid, includeRegions: true)
        XCTAssertTrue(info.exists)
        XCTAssertEqual(info.pid, pid)
        XCTAssertFalse(info.name.isEmpty)
        XCTAssertFalse(info.path.isEmpty)
        XCTAssertTrue(info.path.hasPrefix("/"))
        XCTAssertNotNil(info.arguments)
        XCTAssertEqual(info.ppid, getppid())
        XCTAssertEqual(info.uid, getuid())
        XCTAssertGreaterThan(info.threads ?? 0, 0)
        XCTAssertGreaterThan(info.footprint ?? 0, 0)
        XCTAssertGreaterThan(info.virtualSize ?? 0, 0)
        XCTAssertGreaterThan(info.privateSize ?? 0, 0)
        XCTAssertNotNil(info.sharedSize)
        XCTAssertNotNil(info.cpuNanos)
        XCTAssertGreaterThan(info.unixSyscalls ?? 0, 0)
    }

    func testRegionsAreSkippedUnlessAsked() {
        let info = ProcessInspector.inspect(pid: getpid())
        XCTAssertNil(info.sharedSize)
        XCTAssertNil(info.privateSize)
    }

    func testMissingProcess() {
        XCTAssertFalse(ProcessInspector.inspect(pid: 99_999_999).exists)
        XCTAssertFalse(ProcessInspector.inspect(pid: 0).exists)
        XCTAssertNil(ProcessInspector.openFiles(pid: 99_999_999))
    }

    func testOpenFilesListsAFileWeOpened() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("memtree-inspector-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let entries = try XCTUnwrap(ProcessInspector.openFiles(pid: getpid()))
        let match = entries.first { $0.kind == .file && $0.text.hasSuffix(url.lastPathComponent) }
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.fd, handle.fileDescriptor)
    }

    func testOpenFilesShowsListeningSocket() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { Darwin.close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 1), 0)
        let entries = try XCTUnwrap(ProcessInspector.openFiles(pid: getpid()))
        let entry = entries.first { $0.fd == fd }
        XCTAssertEqual(entry?.kind, .socket)
        XCTAssertTrue(entry?.text.hasPrefix("TCP 127.0.0.1:") == true, entry?.text ?? "")
        XCTAssertTrue(entry?.text.hasSuffix("(LISTEN)") == true, entry?.text ?? "")
    }

    func testCPUTimeFormat() {
        XCTAssertEqual(ProcessInspectorFormat.cpuTime(nanos: nil), "—")
        XCTAssertEqual(ProcessInspectorFormat.cpuTime(nanos: 0), "0:00.00")
        XCTAssertEqual(ProcessInspectorFormat.cpuTime(nanos: 1_230_000_000), "0:01.23")
        XCTAssertEqual(ProcessInspectorFormat.cpuTime(nanos: 754_560_000_000), "12:34.56")
        XCTAssertEqual(ProcessInspectorFormat.cpuTime(nanos: 3_723_450_000_000), "1:02:03.45")
    }

    func testCountFormat() {
        XCTAssertEqual(ProcessInspectorFormat.count(nil), "—")
        XCTAssertEqual(ProcessInspectorFormat.count(0), "0")
        XCTAssertEqual(ProcessInspectorFormat.count(999), "999")
        XCTAssertEqual(ProcessInspectorFormat.count(1_000), "1,000")
        XCTAssertEqual(ProcessInspectorFormat.count(12_345_678), "12,345,678")
    }

    func testCPUPercent() {
        XCTAssertEqual(ProcessInspectorFormat.cpuPercent(previousNanos: 0, currentNanos: 1_000_000_000, elapsedSeconds: 2) ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(ProcessInspectorFormat.cpuPercent(previousNanos: 0, currentNanos: 3_000_000_000, elapsedSeconds: 2) ?? 0, 150, accuracy: 0.001)
        XCTAssertNil(ProcessInspectorFormat.cpuPercent(previousNanos: 5, currentNanos: 1, elapsedSeconds: 2))
        XCTAssertNil(ProcessInspectorFormat.cpuPercent(previousNanos: 0, currentNanos: 1, elapsedSeconds: 0))
        XCTAssertEqual(ProcessInspectorFormat.percent(12.345), "12.3")
        XCTAssertEqual(ProcessInspectorFormat.percent(nil), "—")
    }

    func testOpenFileFormatting() {
        XCTAssertEqual(OpenFileFormat.port(networkOrder: Int32(UInt16(443).bigEndian)), 443)
        XCTAssertEqual(OpenFileFormat.tcpState(1), "LISTEN")
        XCTAssertEqual(OpenFileFormat.tcpState(4), "ESTABLISHED")
        XCTAssertEqual(OpenFileFormat.tcpState(42), "state=42")
        XCTAssertEqual(OpenFileFormat.endpoint(host: "10.0.0.1", port: 80), "10.0.0.1:80")
        XCTAssertEqual(OpenFileFormat.endpoint(host: "fe80::1", port: 80), "[fe80::1]:80")
        XCTAssertEqual(OpenFileFormat.hex(255), "0xff")
        XCTAssertEqual(OpenFileFormat.line(OpenFileEntry(fd: 3, kind: .file, text: "/tmp/a")), "    3  /tmp/a")
        XCTAssertEqual(OpenFileFormat.line(OpenFileEntry(fd: 123456, kind: .other, text: "pipe")), "123456  pipe")
    }

    func testPowerAssertionsDoesNotFail() {
        if let count = PowerAssertions.count(pid: getpid()) {
            XCTAssertGreaterThanOrEqual(count, 0)
        }
    }
}
