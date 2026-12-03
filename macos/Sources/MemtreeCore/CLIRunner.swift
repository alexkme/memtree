import Darwin
import Foundation

public struct CLIResult: Equatable, Sendable {
    public var stdout: String
    public var stderr: String
    public var code: Int32
    public var openURL: String?

    public init(stdout: String, stderr: String, code: Int32, openURL: String? = nil) {
        self.stdout = stdout
        self.stderr = stderr
        self.code = code
        self.openURL = openURL
    }
}

public enum CLIErrors {
    public static func parseFailure(
        arguments: [String],
        error: CLIParseError,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> CLIResult {
        if arguments.contains("--json") {
            return CLIResult(
                stdout: CLIJSON.failure(
                    command: CLIParser.jsonCommandName(arguments),
                    code: CLIJSON.usage,
                    message: error.description,
                    toolVersion: toolVersion,
                    now: now
                ) + "\n",
                stderr: "",
                code: 2
            )
        }
        return CLIResult(
            stdout: "",
            stderr: "\(error.description)\n\n\(CLIHelp.text)\n",
            code: 2
        )
    }
}

public enum CLIRunner {
    public static func execute(
        _ invocation: CLIInvocation,
        historyDirectory: URL? = nil,
        version: String = AppVersion.current,
        build: String = AppVersion.build,
        installSource: InstallSource? = nil,
        updateFetch: UpdateFetch? = nil,
        appControl: AppControl? = nil,
        appLinkOpener: AppLinkOpener? = nil,
        now: Date = Date(),
        processSnapshot: ProcessSnapshot? = nil,
        hostSnapshot: HostSnapshot? = nil
    ) -> CLIResult {
        let directory = historyDirectory ?? AppPaths.supportDirectory()
        switch invocation.command {
        case .version:
            return versionResult(version: version, build: build, json: invocation.json, now: now)
        case .updateCheck:
            return updateCheck(
                version: version,
                source: installSource ?? InstallSource.current(),
                fetch: updateFetch ?? UpdateChecker.liveFetch,
                json: invocation.json,
                now: now
            )
        case .start:
            return (appControl ?? .live).start(json: invocation.json, toolVersion: version, now: now)
        case .stop:
            return (appControl ?? .live).stop(json: invocation.json, toolVersion: version, now: now)
        case .open(let link):
            return openLink(link, json: invocation.json, opener: appLinkOpener ?? .live, toolVersion: version, now: now)
        case .help:
            return help(json: invocation.json, toolVersion: version, now: now)
        case .status:
            return status(json: invocation.json, toolVersion: version, now: now, hostSnapshot: hostSnapshot)
        case .history(let bucket, let count, let since):
            return history(
                bucket: bucket,
                count: count ?? CLIDefaults.historyCount,
                since: since,
                json: invocation.json,
                directory: directory,
                toolVersion: version,
                now: now
            )
        case .top(let sort, let group, let count, let includeMembers):
            return top(
                sort: sort,
                json: invocation.json,
                group: group,
                count: count,
                includeMembers: includeMembers,
                toolVersion: version,
                now: now,
                processSnapshot: processSnapshot
            )
        case .tree(let selector, let depth, let minimumMemory, let sort):
            return processTree(
                selector: selector,
                depth: depth,
                minimumMemory: minimumMemory,
                sort: sort,
                json: invocation.json,
                toolVersion: version,
                now: now,
                processSnapshot: processSnapshot
            )
        case .treeImage(let png, let openAfterWrite, let cpu):
            return treeImage(png: png, openAfterWrite: openAfterWrite, cpu: cpu)
        case .find(let query, let count, let sort, let since):
            return find(
                query: query,
                count: count ?? CLIDefaults.findCount,
                sort: sort,
                json: invocation.json,
                since: since,
                directory: directory,
                toolVersion: version,
                now: now,
                processSnapshot: processSnapshot
            )
        case .pressure(let since):
            return pressure(
                since: since,
                json: invocation.json,
                directory: directory,
                toolVersion: version,
                now: now,
                hostSnapshot: hostSnapshot
            )
        case .diff(let count, let sort, let since):
            return SeriesFormat.diffResult(
                series: GroupSeriesFile.load(directory: directory),
                since: since,
                sort: sort,
                count: count ?? CLIDefaults.diffCount,
                json: invocation.json,
                toolVersion: version,
                now: now
            )
        case .leak(let count, let since):
            return SeriesFormat.leakResult(
                series: GroupSeriesFile.load(directory: directory),
                host: hostRings(directory: directory),
                since: since,
                count: count ?? CLIDefaults.leakCount,
                json: invocation.json,
                toolVersion: version,
                now: now
            )
        case .spike(let count, let since):
            return SeriesFormat.spikeResult(
                series: GroupSeriesFile.load(directory: directory),
                host: hostRings(directory: directory),
                since: since,
                count: count ?? CLIDefaults.spikeCount,
                json: invocation.json,
                toolVersion: version,
                now: now
            )
        case .mcp:
            return CLIResult(stdout: "", stderr: "", code: MCPServer.run())
        }
    }

    private static func help(json: Bool, toolVersion: String, now: Date) -> CLIResult {
        if json {
            let text = CLIJSON.success(command: "help", data: ["text": CLIHelp.text], toolVersion: toolVersion, now: now)
            return CLIResult(stdout: text + "\n", stderr: "", code: 0)
        }
        return CLIResult(stdout: CLIHelp.text + "\n", stderr: "", code: 0)
    }

    private static func openLink(
        _ link: AppLink,
        json: Bool,
        opener: AppLinkOpener,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        let message = "Couldn't open \(link.url.absoluteString). Install Memtree.app and launch it once so the memtree:// links are registered."
        guard opener.open(link.url) else {
            return failure(command: "open", code: CLIJSON.unavailable, message: message, json: json, exit: 1, toolVersion: toolVersion, now: now)
        }
        if json {
            let text = CLIJSON.success(command: "open", data: ["url": link.url.absoluteString], toolVersion: toolVersion, now: now)
            return CLIResult(stdout: text + "\n", stderr: "", code: 0)
        }
        return CLIResult(stdout: "Opened \(link.url.absoluteString)\n", stderr: "", code: 0)
    }

    private static func versionResult(version: String, build: String, json: Bool, now: Date) -> CLIResult {
        if json {
            let text = CLIJSON.success(
                command: "version",
                data: ["build": build, "version": version],
                toolVersion: version,
                now: now
            )
            return CLIResult(stdout: text + "\n", stderr: "", code: 0)
        }
        return CLIResult(stdout: "memtree \(AppVersion.display(version: version, build: build))\n", stderr: "", code: 0)
    }

    private static func updateCheck(version: String, source: InstallSource, fetch: UpdateFetch, json: Bool, now: Date) -> CLIResult {
        let status = UpdateChecker.check(current: version, fetch: fetch)
        let code = UpdateFormat.exitCode(status)
        if json {
            return CLIResult(
                stdout: UpdateFormat.json(current: version, status: status, source: source, toolVersion: version, now: now) + "\n",
                stderr: "",
                code: code
            )
        }
        let text = UpdateFormat.text(current: version, status: status, source: source) + "\n"
        if case .failed = status {
            return CLIResult(stdout: "", stderr: text, code: code)
        }
        return CLIResult(stdout: text, stderr: "", code: code)
    }

    private static func top(
        sort: TopSort,
        json: Bool,
        group: String?,
        count: Int?,
        includeMembers: Bool,
        toolVersion: String,
        now: Date,
        processSnapshot: ProcessSnapshot? = nil
    ) -> CLIResult {
        let snapshot = processSnapshot ?? ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        if let group {
            switch GroupDetail.lookup(snapshot.groups, query: group) {
            case .found(let match):
                let text = json
                    ? GroupDetail.json(group: match, sort: sort, count: count, toolVersion: toolVersion, now: now)
                    : GroupDetail.text(group: match, sort: sort, count: count)
                return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
            case .missing:
                return failure(
                    command: "group",
                    code: CLIJSON.notFound,
                    message: "No matching group: \(group)",
                    json: json,
                    exit: 1,
                    toolVersion: toolVersion,
                    now: now
                )
            case .ambiguous(let names):
                return failure(
                    command: "group",
                    code: CLIJSON.ambiguous,
                    message: "Name matches more than one group: \(names.joined(separator: ", "))",
                    json: json,
                    exit: 1,
                    toolVersion: toolVersion,
                    now: now
                )
            }
        }
        let requested = count ?? CLIDefaults.topCount
        let text = json
            ? TopFormat.json(groups: snapshot.groups, sort: sort, count: requested, includeMembers: includeMembers, toolVersion: toolVersion, now: now)
            : TopFormat.text(groups: snapshot.groups, sort: sort, count: requested)
        return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
    }

    private static func hostRings(directory: URL) -> SeriesHostRings {
        let store = HistoryStore(directory: directory)
        return SeriesHostRings(
            oneMinute: store.samples(bucket: .oneMinute).map(SeriesHostSample.init),
            fiveMinute: store.samples(bucket: .fiveMinute).map(SeriesHostSample.init)
        )
    }

    private static func find(
        query: String,
        count: Int,
        sort: TopSort,
        json: Bool,
        since: Date?,
        directory: URL,
        toolVersion: String,
        now: Date,
        processSnapshot: ProcessSnapshot? = nil
    ) -> CLIResult {
        let snapshot = processSnapshot ?? ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        return FindFormat.result(
            groups: snapshot.groups,
            query: query,
            count: count,
            sort: sort,
            json: json,
            toolVersion: toolVersion,
            now: now,
            since: since,
            series: GroupSeriesFile.load(directory: directory)
        )
    }

    private static func processTree(
        selector: ProcessTreeSelector?,
        depth: Int?,
        minimumMemory: UInt64?,
        sort: ProcessTreeSort,
        json: Bool,
        toolVersion: String,
        now: Date,
        processSnapshot: ProcessSnapshot? = nil
    ) -> CLIResult {
        let snapshot = processSnapshot ?? ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        let rendered = ProcessTreeReport.render(
            members: snapshot.groups.flatMap(\.members),
            selector: selector,
            sort: sort,
            depth: depth,
            minimumMemory: minimumMemory,
            json: json,
            color: !json && isatty(STDOUT_FILENO) != 0,
            toolVersion: toolVersion,
            now: now
        )
        switch rendered {
        case .text(let text):
            return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
        case .notFound(let label):
            return failure(
                command: "tree",
                code: CLIJSON.notFound,
                message: "No matching process: \(label)",
                json: json,
                exit: 1,
                toolVersion: toolVersion,
                now: now
            )
        }
    }

    private static func treeImage(png: String, openAfterWrite: Bool, cpu: Bool) -> CLIResult {
        let snapshot = ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        let mode: TreemapMode = cpu ? .cpu : .memory
        let items = TreemapPaging.items(groups: snapshot.groups, mode: mode)
        let page = TreemapPaging.page(items: items, offset: 0)
        let bounds = TreemapRect(x: 0, y: 0, width: Double(TreemapRenderer.pngSize.width), height: Double(TreemapRenderer.pngSize.height))
        let tiles = TreemapRenderer.tiles(page: page, mode: mode, in: bounds)
        let url = URL(fileURLWithPath: png)
        do {
            try TreemapRenderer.writePNG(tiles, to: url)
        } catch {
            return CLIResult(stdout: "", stderr: "Couldn't write PNG: \(png)\n", code: 1)
        }
        let message = "Saved PNG: \(png)\n"
        return CLIResult(stdout: message, stderr: "", code: 0, openURL: openAfterWrite ? url.path : nil)
    }

    private static func status(json: Bool, toolVersion: String, now: Date, hostSnapshot supplied: HostSnapshot? = nil) -> CLIResult {
        guard let snapshot = supplied ?? hostSnapshot() else {
            return failure(
                command: "status",
                code: CLIJSON.unavailable,
                message: "Couldn't read memory.",
                json: json,
                exit: 1,
                toolVersion: toolVersion,
                now: now
            )
        }
        let text = json
            ? StatusFormat.json(snapshot, toolVersion: toolVersion, now: now)
            : StatusFormat.text(snapshot)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    private static func pressure(
        since: Date?,
        json: Bool,
        directory: URL,
        toolVersion: String,
        now: Date,
        hostSnapshot supplied: HostSnapshot? = nil
    ) -> CLIResult {
        guard let snapshot = supplied ?? hostSnapshot() else {
            return failure(
                command: "pressure",
                code: CLIJSON.unavailable,
                message: "Couldn't read memory.",
                json: json,
                exit: 1,
                toolVersion: toolVersion,
                now: now
            )
        }
        let samples: [HistorySample]
        if let since {
            let store = HistoryStore(directory: directory)
            samples = PressureFormat.samples(
                oneMinute: store.samples(bucket: .oneMinute),
                fiveMinute: store.samples(bucket: .fiveMinute),
                since: since
            )
        } else {
            samples = []
        }
        let text = json
            ? PressureFormat.json(snapshot: snapshot, samples: samples, since: since, toolVersion: toolVersion, now: now)
            : PressureFormat.text(snapshot: snapshot, samples: samples, since: since)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    private static func history(
        bucket: HistoryBucket,
        count: Int,
        since: Date?,
        json: Bool,
        directory: URL,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        let store = HistoryStore(directory: directory)
        let samples = store.samples(bucket: bucket)
        let text = json
            ? HistoryFormat.json(samples: samples, bucket: bucket, count: count, since: since, toolVersion: toolVersion, now: now)
            : HistoryFormat.text(samples: samples, bucket: bucket, count: count, since: since)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    private static func hostSnapshot() -> HostSnapshot? {
        let first = HostSampler.cpuTicks()
        Thread.sleep(forTimeInterval: 0.2)
        return HostSampler.snapshot(previousCPU: first)
    }

    private static func failure(
        command: String,
        code: String,
        message: String,
        json: Bool,
        exit: Int32,
        toolVersion: String,
        now: Date
    ) -> CLIResult {
        if json {
            return CLIResult(
                stdout: CLIJSON.failure(command: command, code: code, message: message, toolVersion: toolVersion, now: now) + "\n",
                stderr: "",
                code: exit
            )
        }
        return CLIResult(stdout: "", stderr: message + "\n", code: exit)
    }
}
