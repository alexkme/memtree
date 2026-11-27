import Foundation

public struct CLIResult: Equatable, Sendable {
    public var stdout: String
    public var stderr: String
    public var code: Int32

    public init(stdout: String, stderr: String, code: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.code = code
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
        case .top, .tree:
            return CLIResult(stdout: "", stderr: "이 명령은 아직 준비되지 않았습니다.\n", code: 1)
        }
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
