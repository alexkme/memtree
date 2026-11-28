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

public enum CLIRunner {
    public static func execute(
        _ invocation: CLIInvocation,
        historyDirectory: URL? = nil,
        version: String = AppVersion.current,
        build: String = AppVersion.build,
        installSource: InstallSource? = nil,
        updateFetch: UpdateFetch? = nil,
        appControl: AppControl? = nil,
        appLinkOpener: AppLinkOpener? = nil
    ) -> CLIResult {
        switch invocation.command {
        case .version:
            return versionResult(version: version, build: build, json: invocation.json)
        case .updateCheck:
            return updateCheck(
                version: version,
                source: installSource ?? InstallSource.current(),
                fetch: updateFetch ?? UpdateChecker.liveFetch,
                json: invocation.json
            )
        case .start:
            return (appControl ?? .live).start(json: invocation.json)
        case .stop:
            return (appControl ?? .live).stop(json: invocation.json)
        case .open(let link):
            return openLink(link, json: invocation.json, opener: appLinkOpener ?? .live)
        case .help:
            return CLIResult(stdout: CLIHelp.text + "\n", stderr: "", code: 0)
        case .status:
            return status(json: invocation.json)
        case .history(let bucket):
            let directory = historyDirectory ?? AppPaths.supportDirectory()
            return history(bucket: bucket, json: invocation.json, directory: directory)
        case .top(let sort, let group):
            return top(sort: sort, json: invocation.json, group: group)
        case .tree(let selector, let depth, let minimumMemory, let sort):
            return processTree(
                selector: selector,
                depth: depth,
                minimumMemory: minimumMemory,
                sort: sort,
                json: invocation.json
            )
        case .treeImage(let png, let openAfterWrite, let cpu):
            return treeImage(png: png, openAfterWrite: openAfterWrite, cpu: cpu)
        }
    }

    private static func openLink(_ link: AppLink, json: Bool, opener: AppLinkOpener) -> CLIResult {
        guard opener.open(link.url) else {
            return CLIResult(
                stdout: "",
                stderr: "Couldn't open \(link.url.absoluteString). Install Memtree.app and launch it once so the memtree:// links are registered.\n",
                code: 1
            )
        }
        if json {
            let object = ["url": link.url.absoluteString]
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
            return CLIResult(stdout: (String(data: data, encoding: .utf8) ?? "{}") + "\n", stderr: "", code: 0)
        }
        return CLIResult(stdout: "Opened \(link.url.absoluteString)\n", stderr: "", code: 0)
    }

    private static func versionResult(version: String, build: String, json: Bool) -> CLIResult {
        if json {
            let object = ["build": build, "version": version]
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
            return CLIResult(stdout: (String(data: data, encoding: .utf8) ?? "{}") + "\n", stderr: "", code: 0)
        }
        return CLIResult(stdout: "memtree \(AppVersion.display(version: version, build: build))\n", stderr: "", code: 0)
    }

    private static func updateCheck(version: String, source: InstallSource, fetch: UpdateFetch, json: Bool) -> CLIResult {
        let status = UpdateChecker.check(current: version, fetch: fetch)
        let code = UpdateFormat.exitCode(status)
        if json {
            return CLIResult(stdout: UpdateFormat.json(current: version, status: status, source: source) + "\n", stderr: "", code: code)
        }
        let text = UpdateFormat.text(current: version, status: status, source: source) + "\n"
        if case .failed = status {
            return CLIResult(stdout: "", stderr: text, code: code)
        }
        return CLIResult(stdout: text, stderr: "", code: code)
    }

    private static func top(sort: TopSort, json: Bool, group: String?) -> CLIResult {
        let snapshot = ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        if let group {
            switch GroupDetail.lookup(snapshot.groups, query: group) {
            case .found(let match):
                let text = json
                    ? GroupDetail.json(group: match, sort: sort)
                    : GroupDetail.text(group: match, sort: sort)
                return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
            case .missing:
                return CLIResult(stdout: "", stderr: "No matching group: \(group)\n", code: 1)
            case .ambiguous(let names):
                return CLIResult(stdout: "", stderr: "Name matches more than one group: \(names.joined(separator: ", "))\n", code: 1)
            }
        }
        let text = json
            ? TopFormat.json(groups: snapshot.groups, sort: sort)
            : TopFormat.text(groups: snapshot.groups, sort: sort)
        return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
    }

    private static func processTree(
        selector: ProcessTreeSelector?,
        depth: Int?,
        minimumMemory: UInt64?,
        sort: ProcessTreeSort,
        json: Bool
    ) -> CLIResult {
        let snapshot = ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        let rendered = ProcessTreeReport.render(
            members: snapshot.groups.flatMap(\.members),
            selector: selector,
            sort: sort,
            depth: depth,
            minimumMemory: minimumMemory,
            json: json,
            color: !json && isatty(STDOUT_FILENO) != 0
        )
        switch rendered {
        case .text(let text):
            return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
        case .notFound(let label):
            return CLIResult(stdout: "", stderr: "No matching process: \(label)\n", code: 1)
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

    private static func status(json: Bool) -> CLIResult {
        let first = HostSampler.cpuTicks()
        Thread.sleep(forTimeInterval: 0.2)
        guard let snapshot = HostSampler.snapshot(previousCPU: first) else {
            return CLIResult(stdout: "", stderr: "Couldn't read memory.\n", code: 1)
        }
        let text = json ? StatusFormat.json(snapshot) : StatusFormat.text(snapshot)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }

    private static func history(bucket: HistoryBucket, json: Bool, directory: URL) -> CLIResult {
        let store = HistoryStore(directory: directory)
        let samples = store.samples(bucket: bucket)
        let text = json
            ? HistoryFormat.json(samples: samples, bucket: bucket)
            : HistoryFormat.text(samples: samples, bucket: bucket)
        return CLIResult(stdout: text + "\n", stderr: "", code: 0)
    }
}
