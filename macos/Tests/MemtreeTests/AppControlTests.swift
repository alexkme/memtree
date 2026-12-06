import XCTest
@testable import MemtreeCore

private final class FakeSystem: @unchecked Sendable {
    var pids: [Int32] = []
    var app: URL? = URL(fileURLWithPath: "/Applications/Memtree.app")
    var launchWorks = true
    var launches: [URL] = []
    var terminations = 0
    var startsOnLaunch = true
    var quitsOnTerminate = true

    var control: AppControl {
        AppControl(
            findApp: { self.app },
            runningPIDs: { self.pids },
            launch: { url in
                self.launches.append(url)
                if self.launchWorks && self.startsOnLaunch { self.pids = [4242] }
                return self.launchWorks
            },
            terminate: {
                self.terminations += 1
                if self.quitsOnTerminate { self.pids = [] }
            },
            wait: { _, condition in condition() }
        )
    }
}

final class AppControlTests: XCTestCase {
    func testParsesStartAndStop() throws {
        XCTAssertEqual(try CLIParser.parse(["memtree", "start"]).command, .start)
        XCTAssertEqual(try CLIParser.parse(["memtree", "stop"]).command, .stop)
        XCTAssertFalse(CLIParser.isGUILaunch(["memtree", "start"]))
        XCTAssertTrue(CLIHelp.text.contains("memtree start"))
        XCTAssertTrue(CLIHelp.text.contains("memtree stop"))
    }

    func testStartLaunchesWhenNotRunning() {
        let system = FakeSystem()
        let result = system.control.start(json: false)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(system.launches.count, 1)
        XCTAssertTrue(result.stdout.contains("Started memtree (pid 4242)"))
    }

    func testStartDoesNotLaunchTwice() {
        let system = FakeSystem()
        system.pids = [77]
        let result = system.control.start(json: false)
        XCTAssertEqual(result.code, 0)
        XCTAssertTrue(system.launches.isEmpty)
        XCTAssertEqual(result.stdout, "memtree is already running (pid 77).\n")
    }

    func testStartReportsMissingApp() {
        let system = FakeSystem()
        system.app = nil
        let result = system.control.start(json: false)
        XCTAssertEqual(result.code, 1)
        XCTAssertTrue(result.stderr.contains("Couldn't find Memtree.app"))
        XCTAssertTrue(system.launches.isEmpty)
    }

    func testStartReportsLaunchFailureAndNoShow() {
        let failing = FakeSystem()
        failing.launchWorks = false
        XCTAssertEqual(failing.control.start(json: false).code, 1)
        let silent = FakeSystem()
        silent.startsOnLaunch = false
        let result = silent.control.start(json: false)
        XCTAssertEqual(result.code, 1)
        XCTAssertTrue(result.stderr.contains("did not appear"))
    }

    func testStopQuitsRunningApp() {
        let system = FakeSystem()
        system.pids = [9]
        let result = system.control.stop(json: false)
        XCTAssertEqual(result.stdout, "Stopped memtree.\n")
        XCTAssertEqual(system.terminations, 1)
    }

    func testStopWhenNotRunningDoesNothing() {
        let system = FakeSystem()
        let result = system.control.stop(json: false)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.stdout, "memtree is not running.\n")
        XCTAssertEqual(system.terminations, 0)
    }

    func testStopReportsStubbornApp() {
        let system = FakeSystem()
        system.pids = [9]
        system.quitsOnTerminate = false
        XCTAssertEqual(system.control.stop(json: false).code, 1)
    }

    func testJSONOutput() throws {
        let system = FakeSystem()
        system.pids = [5]
        let started = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(system.control.start(json: true, toolVersion: SupportVersion.short).stdout.utf8)) as? [String: Any])
        XCTAssertEqual(started["ok"] as? Bool, true)
        XCTAssertEqual(started["command"] as? String, "start")
        XCTAssertEqual(started["schema_version"] as? Int, 1)
        XCTAssertEqual(started["platform"] as? String, "macos")
        let startedData = try XCTUnwrap(started["data"] as? [String: Any])
        XCTAssertEqual(startedData["status"] as? String, "already_running")
        XCTAssertEqual(startedData["pid"] as? Int, 5)
        let stopped = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(FakeSystem().control.stop(json: true, toolVersion: SupportVersion.short).stdout.utf8)) as? [String: Any])
        XCTAssertEqual(stopped["command"] as? String, "stop")
        XCTAssertEqual((stopped["data"] as? [String: Any])?["status"] as? String, "not_running")
        let missing = FakeSystem()
        missing.app = nil
        let failed = missing.control.start(json: true, toolVersion: SupportVersion.short)
        XCTAssertEqual(failed.code, 1)
        let errorObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(failed.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(errorObject["ok"] as? Bool, false)
        XCTAssertNil(errorObject["data"])
        XCTAssertEqual((errorObject["error"] as? [String: Any])?["code"] as? String, "unavailable")
    }

    func testRunnerUsesInjectedControl() {
        let system = FakeSystem()
        let result = CLIRunner.execute(CLIInvocation(json: false, command: .start), appControl: system.control)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(system.launches.count, 1)
    }

    // MARK: locating the app

    func testCandidatesFromInsideApp() {
        let paths = AppLocator.candidates(
            executablePath: "/Applications/Memtree.app/Contents/MacOS/memtree", home: "/Users/x")
        XCTAssertEqual(paths.first, "/Applications/Memtree.app")
    }

    func testCandidatesFromHomebrewKeg() {
        let paths = AppLocator.candidates(
            executablePath: "/opt/homebrew/Cellar/memtree/0.1.0/Memtree.app/Contents/MacOS/memtree", home: "/Users/x")
        XCTAssertEqual(paths.first, "/opt/homebrew/Cellar/memtree/0.1.0/Memtree.app")
        XCTAssertTrue(paths.contains("/opt/homebrew/opt/memtree/Memtree.app"))
    }

    func testCandidatesFromBareBinaryIncludeProjectFolderAndApplications() {
        let paths = AppLocator.candidates(
            executablePath: "/Users/x/src/memtree/.build/release/memtree", home: "/Users/x")
        XCTAssertTrue(paths.contains("/Users/x/src/memtree/.build/release/Memtree.app"))
        XCTAssertTrue(paths.contains("/Applications/Memtree.app"))
        XCTAssertTrue(paths.contains("/Users/x/Applications/Memtree.app"))
        XCTAssertEqual(Set(paths).count, paths.count)
    }

    func testFindPicksFirstExisting() {
        let found = AppLocator.find(
            executablePath: "/opt/homebrew/Cellar/memtree/0.1.0/Memtree.app/Contents/MacOS/memtree",
            home: "/Users/x",
            exists: { $0 == "/Applications/Memtree.app" || $0 == "/opt/homebrew/Cellar/memtree/0.1.0/Memtree.app" }
        )
        XCTAssertEqual(found?.path, "/opt/homebrew/Cellar/memtree/0.1.0/Memtree.app")
        XCTAssertNil(AppLocator.find(executablePath: "/x/memtree", home: "/h", exists: { _ in false }))
    }
}
