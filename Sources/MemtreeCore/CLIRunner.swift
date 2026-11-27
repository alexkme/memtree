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
        historyDirectory: URL? = nil
    ) -> CLIResult {
        switch invocation.command {
        case .help:
            return CLIResult(stdout: CLIHelp.text + "\n", stderr: "", code: 0)
        case .status:
            return status(json: invocation.json)
        case .history(let bucket):
            let directory = historyDirectory ?? AppPaths.supportDirectory()
            return history(bucket: bucket, json: invocation.json, directory: directory)
        case .top(let sort):
            return top(sort: sort, json: invocation.json)
        case .tree(let png, let openAfterWrite, let cpu):
            return tree(png: png, openAfterWrite: openAfterWrite, cpu: cpu)
        }
    }

    private static func top(sort: TopSort, json: Bool) -> CLIResult {
        let snapshot = ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
        let text = json
            ? TopFormat.json(groups: snapshot.groups, sort: sort)
            : TopFormat.text(groups: snapshot.groups, sort: sort)
        return CLIResult(stdout: text.hasSuffix("\n") ? text : text + "\n", stderr: "", code: 0)
    }

    private static func tree(png: String, openAfterWrite: Bool, cpu: Bool) -> CLIResult {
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
            return CLIResult(stdout: "", stderr: "PNG를 쓰지 못했습니다: \(png)\n", code: 1)
        }
        let message = "PNG를 저장했습니다: \(png)\n"
        return CLIResult(stdout: message, stderr: "", code: 0, openURL: openAfterWrite ? url.path : nil)
    }

    private static func status(json: Bool) -> CLIResult {
        let first = HostSampler.cpuTicks()
        Thread.sleep(forTimeInterval: 0.2)
        guard let snapshot = HostSampler.snapshot(previousCPU: first) else {
            return CLIResult(stdout: "", stderr: "메모리 정보를 읽지 못했습니다.\n", code: 1)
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
