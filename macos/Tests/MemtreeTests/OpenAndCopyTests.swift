import Darwin
import XCTest
@testable import MemtreeCore

private final class OpenedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URL] = []
    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
    func add(_ url: URL) {
        lock.lock()
        stored.append(url)
        lock.unlock()
    }
}

final class AppLinkTests: XCTestCase {
    func testTreemapLinks() {
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://treemap")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://treemap/mem")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://treemap/")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://treemap/cpu")!), .treemap(cpu: true))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://treemap/disk")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://nope")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "https://example.com")!), .treemap(cpu: false))
    }

    func testProcessListLinks() {
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://tree")!), .processList(pid: nil))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://tree/42")!), .processList(pid: 42))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://tree/0")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://tree/abc")!), .treemap(cpu: false))
        XCTAssertEqual(AppLink.parse(URL(string: "memtree://tree/42/extra")!), .treemap(cpu: false))
    }

    func testLinksRoundTrip() {
        for link in [AppLink.treemap(cpu: false), .treemap(cpu: true), .processList(pid: nil), .processList(pid: 7)] {
            XCTAssertEqual(AppLink.parse(link.url), link)
        }
    }

    func testOpenCommand() throws {
        XCTAssertEqual(
            try CLIParser.parse(["memtree", "open", "treemap"]).command,
            .open(.treemap(cpu: false))
        )
        XCTAssertEqual(
            try CLIParser.parse(["memtree", "open", "treemap", "mem"]).command,
            .open(.treemap(cpu: false))
        )
        XCTAssertEqual(
            try CLIParser.parse(["memtree", "open", "treemap", "cpu"]).command,
            .open(.treemap(cpu: true))
        )
        XCTAssertEqual(
            try CLIParser.parse(["memtree", "open", "tree"]).command,
            .open(.processList(pid: nil))
        )
        XCTAssertEqual(
            try CLIParser.parse(["memtree", "open", "tree", "15"]).command,
            .open(.processList(pid: 15))
        )
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "open"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingOpenTarget)
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "open", "tree", "nope"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidPID("nope"))
        }
    }

    func testOpenCallsTheURLAndDoesNotStartASecondWay() {
        let opened = OpenedURLs()
        let opener = AppLinkOpener { url in
            opened.add(url)
            return true
        }
        let result = CLIRunner.execute(
            CLIInvocation(json: false, command: .open(.treemap(cpu: true))),
            appLinkOpener: opener
        )
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(opened.urls, [URL(string: "memtree://treemap/cpu")!])
        XCTAssertTrue(result.stdout.contains("memtree://treemap/cpu"))
    }
}

final class ProcessCopyTests: XCTestCase {
    func testSelectedRowsAreOneLineEach() {
        let rows = [
            ProcessCopySubject(pid: 2, name: "beta", path: "/bin/beta", arguments: ["/bin/beta", "-v"]),
            ProcessCopySubject(pid: 1, name: "alpha", path: "/bin/alpha", arguments: nil)
        ]
        XCTAssertEqual(ProcessCopy.lines(rows, field: .pid), "2\n1")
        XCTAssertEqual(ProcessCopy.lines(rows, field: .name), "beta\nalpha")
        XCTAssertEqual(ProcessCopy.lines(rows, field: .path), "/bin/beta\n/bin/alpha")
        XCTAssertEqual(ProcessCopy.lines(rows, field: .commandLine), "/bin/beta -v\n/bin/alpha")
    }

    func testCommandLineQuotesSpacesAndFallsBackToThePath() {
        let quoted = ProcessCopySubject(pid: 3, name: "app", path: "/Apps/My App", arguments: ["/Apps/My App", "two words"])
        XCTAssertEqual(ProcessCopy.line(quoted, field: .commandLine), "\"/Apps/My App\" \"two words\"")
        let bare = ProcessCopySubject(pid: 4, name: "gone", path: "/bin/gone", arguments: nil)
        XCTAssertEqual(ProcessCopy.line(bare, field: .commandLine), "/bin/gone")
    }

    func testSubtreeMatchesTheTreeCommandWithoutColor() {
        let child = node(2, name: "child")
        let root = node(1, name: "root", children: [child])
        let other = node(9, name: "other")
        let text = ProcessCopy.subtrees([root, other])
        let expected = [
            ProcessTreeFormat.text([root], color: false),
            ProcessTreeFormat.text([other], color: false)
        ].joined(separator: "\n\n")
        XCTAssertEqual(text, expected)
        XCTAssertTrue(text.contains("PID"))
        XCTAssertTrue(text.contains("└─ "))
        XCTAssertTrue(text.contains("root"))
        XCTAssertTrue(text.contains("child"))
        XCTAssertFalse(text.contains("\u{001B}"))
    }

    private func node(_ pid: Int32, name: String, children: [ProcessTreeNode] = []) -> ProcessTreeNode {
        ProcessTreeNode(
            member: GroupMember(pid: pid, uid: 0, name: name, path: "/bin/\(name)", footprint: nil, cpuPercent: nil),
            children: children,
            totalFootprint: nil,
            totalCPU: nil
        )
    }
}

final class ProcessOriginTests: XCTestCase {
    func testParentChainWalksUpToLaunchd() {
        let lookup: (Int32) -> (name: String, ppid: Int32)? = { pid in
            switch pid {
            case 10: return ("helper", 5)
            case 5: return ("App", 1)
            case 1: return ("launchd", 0)
            default: return nil
            }
        }
        let walked = ProcessOriginLogic.parentChain(ppid: 10, lookup: lookup)
        XCTAssertEqual(walked.chain.map(\.pid), [10, 5, 1])
        XCTAssertEqual(walked.chain.map(\.name), ["helper", "App", "launchd"])
        XCTAssertFalse(walked.unreadable)
    }

    func testUnreadableParentEndsTheChain() {
        let walked = ProcessOriginLogic.parentChain(ppid: 4) { pid in
            pid == 4 ? ("child", 9) : nil
        }
        XCTAssertEqual(walked.chain.map(\.pid), [4])
        XCTAssertTrue(walked.unreadable)
    }

    func testLaunchdLabelOrphanAndUnavailable() {
        XCTAssertEqual(
            ProcessOriginLogic.launchdField(parentIsLaunchd: true, label: .value("com.example.job")),
            .value("com.example.job")
        )
        XCTAssertEqual(ProcessOriginLogic.launchdField(parentIsLaunchd: true, label: .none), .orphan)
        XCTAssertEqual(ProcessOriginLogic.launchdField(parentIsLaunchd: true, label: .unavailable), .unavailable)
        XCTAssertEqual(ProcessOriginLogic.launchdField(parentIsLaunchd: false, label: .none), .none)
        XCTAssertEqual(OriginText.orphan.display, "Orphan")
        XCTAssertEqual(OriginText.unavailable.display, "Unavailable")
    }

    func testServiceNameComesFromTheEnvironmentBlock() {
        var bytes: [UInt8] = [1, 0, 0, 0]
        bytes += Array("/bin/job\0\0".utf8)
        bytes += Array("/bin/job\0".utf8)
        bytes += Array("XPC_SERVICE_NAME=com.example.job\0".utf8)
        bytes += Array("HOME=/tmp\0".utf8)
        let environment = ProcessArguments.environment(parsing: bytes)
        XCTAssertEqual(environment["XPC_SERVICE_NAME"], "com.example.job")
        XCTAssertEqual(environment["HOME"], "/tmp")
        XCTAssertEqual(ProcessOriginLogic.labelRead(environment: environment), .value("com.example.job"))
        XCTAssertEqual(ProcessOriginLogic.labelRead(environment: [:]), .none)
        XCTAssertEqual(ProcessOriginLogic.labelRead(environment: nil), .unavailable)
    }

    func testListeningPortsIgnoreOtherSockets() {
        let entries = [
            OpenFileEntry(fd: 3, kind: .socket, text: "TCP 127.0.0.1:9 (LISTEN)"),
            OpenFileEntry(fd: 4, kind: .socket, text: "TCP *:80 (LISTEN)"),
            OpenFileEntry(fd: 5, kind: .socket, text: "TCP 127.0.0.1:9->127.0.0.1:10 (ESTABLISHED)"),
            OpenFileEntry(fd: 6, kind: .file, text: "/tmp/x")
        ]
        XCTAssertEqual(
            ProcessOriginLogic.listeningPorts(from: entries),
            .value("TCP 127.0.0.1:9, TCP *:80")
        )
        XCTAssertEqual(ProcessOriginLogic.listeningPorts(from: []), .none)
        XCTAssertEqual(ProcessOriginLogic.listeningPorts(from: nil), .unavailable)
    }

    func testParentLookupFallsBackToSysctl() {
        XCTAssertEqual(
            ProcessParentLookup.resolve(libproc: nil, sysctl: ProcessParentInfo(name: "launchd", ppid: 0))?.name,
            "launchd"
        )
        XCTAssertEqual(
            ProcessParentLookup.resolve(
                libproc: ProcessParentInfo(name: "node", ppid: 1),
                sysctl: ProcessParentInfo(name: "other", ppid: 2)
            )?.name,
            "node"
        )
        XCTAssertNil(ProcessParentLookup.resolve(libproc: nil, sysctl: nil))
    }

    func testCLIWithoutABundleIsADash() {
        XCTAssertEqual(ResponsibleAppText.display(readFailed: false, bundle: nil, subjectIsApp: false), .none)
        XCTAssertEqual(ResponsibleAppText.display(readFailed: true, bundle: nil, subjectIsApp: false), .none)
        XCTAssertEqual(OriginText.none.display, "—")
        XCTAssertEqual(ResponsibleAppText.display(readFailed: true, bundle: nil, subjectIsApp: true), .unavailable)
        XCTAssertEqual(ResponsibleAppText.display(readFailed: false, bundle: "Cursor", subjectIsApp: false), .value("Cursor"))
    }

    func testCurrentProcessReachesLaunchd() {
        let origin = ProcessOriginReader.read(pid: getpid(), files: [])
        XCTAssertFalse(origin.parentsUnreadable, "parents \(origin.parents)")
        XCTAssertEqual(origin.parents.last?.pid, 1)
        XCTAssertNotEqual(origin.responsibleName, .unavailable)
    }

    func testCurrentProcessOriginDoesNotFailTheRead() {
        let origin = ProcessOriginReader.read(pid: getpid(), files: [])
        switch origin.workingDirectory {
        case .value(let path):
            XCTAssertTrue(path.hasPrefix("/"))
        case .unavailable:
            break
        default:
            XCTFail("working directory should be a path or Unavailable")
        }
        XCTAssertFalse(origin.parents.isEmpty)
        XCTAssertNotEqual(origin.responsibleName, .orphan)
    }

    func testMissingProcessIsUnavailable() {
        let origin = ProcessOriginReader.read(pid: 0, files: nil)
        XCTAssertEqual(origin.workingDirectory, .unavailable)
        XCTAssertTrue(origin.parentsUnreadable)
        XCTAssertEqual(origin.responsibleName, .unavailable)
        XCTAssertEqual(origin.tty, .unavailable)
        XCTAssertEqual(origin.listeningPorts, .unavailable)
    }
}
