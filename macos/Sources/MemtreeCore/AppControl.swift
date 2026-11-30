import AppKit
import Foundation

/// `memtree start` and `memtree stop`: launch or quit the menu bar app from a terminal.
///
/// The app is started with `open`, so it is detached from the terminal and runs as Memtree.app
/// (which "Start at Login" needs). Everything that touches the system is injectable for tests.
public struct AppControl: Sendable {
    public static let bundleIdentifier = "app.memtree"

    public var findApp: @Sendable () -> URL?
    public var runningPIDs: @Sendable () -> [Int32]
    public var launch: @Sendable (URL) -> Bool
    public var terminate: @Sendable () -> Void
    public var wait: @Sendable (_ timeout: TimeInterval, _ condition: @Sendable () -> Bool) -> Bool

    public init(
        findApp: @escaping @Sendable () -> URL?,
        runningPIDs: @escaping @Sendable () -> [Int32],
        launch: @escaping @Sendable (URL) -> Bool,
        terminate: @escaping @Sendable () -> Void,
        wait: @escaping @Sendable (_ timeout: TimeInterval, _ condition: @Sendable () -> Bool) -> Bool
    ) {
        self.findApp = findApp
        self.runningPIDs = runningPIDs
        self.launch = launch
        self.terminate = terminate
        self.wait = wait
    }

    public static let live = AppControl(
        findApp: { AppLocator.find(executablePath: AppLocator.currentExecutablePath()) },
        runningPIDs: {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                .map { $0.processIdentifier }
                .sorted()
        },
        launch: { url in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [url.path]
            do {
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus == 0
            } catch {
                return false
            }
        },
        terminate: {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier) {
                app.terminate()
            }
        },
        wait: { timeout, condition in
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if condition() { return true }
                Thread.sleep(forTimeInterval: 0.1)
            }
            return condition()
        }
    )

    public func start(json: Bool, toolVersion: String = AppVersion.current, now: Date = Date()) -> CLIResult {
        let running = runningPIDs()
        if let pid = running.first {
            return Self.result(json: json, command: "start", status: "already_running", pid: pid,
                               text: "memtree is already running (pid \(pid)).", code: 0,
                               toolVersion: toolVersion, now: now)
        }
        guard let app = findApp() else {
            return Self.failure(json: json, command: "start", codeName: CLIJSON.unavailable,
                                text: AppLocator.notFoundMessage, toolVersion: toolVersion, now: now)
        }
        guard launch(app) else {
            return Self.failure(json: json, command: "start", codeName: CLIJSON.io,
                                text: "Couldn't start \(app.path).", toolVersion: toolVersion, now: now)
        }
        if wait(5, { !runningPIDs().isEmpty }), let pid = runningPIDs().first {
            return Self.result(json: json, command: "start", status: "started", pid: pid,
                               text: "Started memtree (pid \(pid)) from \(app.path).", code: 0,
                               toolVersion: toolVersion, now: now)
        }
        return Self.failure(
            json: json, command: "start", codeName: CLIJSON.io,
            text: "Started \(app.path), but memtree did not appear to be running after 5 seconds.",
            toolVersion: toolVersion, now: now
        )
    }

    public func stop(json: Bool, toolVersion: String = AppVersion.current, now: Date = Date()) -> CLIResult {
        let running = runningPIDs()
        guard !running.isEmpty else {
            return Self.result(json: json, command: "stop", status: "not_running", pid: nil,
                               text: "memtree is not running.", code: 0, toolVersion: toolVersion, now: now)
        }
        terminate()
        if wait(5, { runningPIDs().isEmpty }) {
            return Self.result(json: json, command: "stop", status: "stopped", pid: nil,
                               text: "Stopped memtree.", code: 0, toolVersion: toolVersion, now: now)
        }
        return Self.failure(json: json, command: "stop", codeName: CLIJSON.io,
                            text: "memtree is still running after 5 seconds.", toolVersion: toolVersion, now: now)
    }

    private static func result(
        json: Bool,
        command: String,
        status: String,
        pid: Int32?,
        text: String,
        code: Int32,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        if json {
            var data: [String: Any] = ["status": status]
            if let pid { data["pid"] = Int(pid) }
            let body = CLIJSON.success(command: command, data: data, toolVersion: toolVersion, now: now)
            return CLIResult(stdout: body + "\n", stderr: "", code: code)
        }
        return CLIResult(stdout: text + "\n", stderr: "", code: code)
    }

    private static func failure(
        json: Bool,
        command: String,
        codeName: String,
        text: String,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        if json {
            let body = CLIJSON.failure(command: command, code: codeName, message: text, toolVersion: toolVersion, now: now)
            return CLIResult(stdout: body + "\n", stderr: "", code: 1)
        }
        return CLIResult(stdout: "", stderr: text + "\n", code: 1)
    }
}

public enum AppLocator {
    public static let notFoundMessage =
        "Couldn't find Memtree.app. Put it in /Applications, or install with Homebrew: brew install alexkme/tap/memtree"

    public static func currentExecutablePath() -> String {
        let url = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        return url.resolvingSymlinksInPath().path
    }

    /// Places to look for Memtree.app, best first. `executablePath` should have symlinks resolved.
    public static func candidates(executablePath: String, home: String) -> [String] {
        var paths: [String] = []
        // Run from inside the app: .../Memtree.app/Contents/MacOS/memtree
        let parts = executablePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if let index = parts.lastIndex(where: { $0.hasSuffix(".app") }) {
            paths.append("/" + parts[...index].joined(separator: "/"))
        }
        // Homebrew keg: .../Cellar/memtree/<version>/...
        if let cellar = parts.firstIndex(of: "Cellar"), cellar + 2 < parts.count, parts[cellar + 1] == "memtree" {
            let keg = "/" + parts[...(cellar + 2)].joined(separator: "/")
            paths.append(keg + "/Memtree.app")
            let prefix = "/" + parts[..<cellar].joined(separator: "/")
            paths.append(prefix + "/opt/memtree/Memtree.app")
        }
        // A bare binary with the app beside it, or in the project folder (.build/<arch>/<config>).
        let directory = (executablePath as NSString).deletingLastPathComponent
        paths.append(directory + "/Memtree.app")
        paths.append((directory as NSString).deletingLastPathComponent + "/Memtree.app")
        paths.append("/Applications/Memtree.app")
        paths.append(home + "/Applications/Memtree.app")
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    public static func find(
        executablePath: String,
        home: String = NSHomeDirectory(),
        exists: (String) -> Bool = { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path + "/Contents/Info.plist", isDirectory: &isDirectory)
                && !isDirectory.boolValue
        }
    ) -> URL? {
        candidates(executablePath: executablePath, home: home)
            .first(where: exists)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
}
