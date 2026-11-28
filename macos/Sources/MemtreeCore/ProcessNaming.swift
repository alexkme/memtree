import Foundation

/// pid와 시작 시각이 같은 프로세스는 표시 이름을 다시 계산하지 않는다.
public final class ProcessPresentationCache: @unchecked Sendable {
    public static let shared = ProcessPresentationCache()

    private struct Entry {
        var startedAt: Date?
        var path: String
        var presentation: ProcessPresentation?
    }

    private let lock = NSLock()
    private var entries: [Int32: Entry] = [:]

    public init() {}

    /// nil이면 아직 없다. `.some(nil)`이면 맞춰 봤지만 바꿀 이름이 없다.
    public func lookup(pid: Int32, startedAt: Date?, path: String) -> ProcessPresentation?? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[pid], same(entry, startedAt: startedAt, path: path) else { return nil }
        return .some(entry.presentation)
    }

    public func store(pid: Int32, startedAt: Date?, path: String, presentation: ProcessPresentation?) {
        lock.lock()
        entries[pid] = Entry(startedAt: startedAt, path: path, presentation: presentation)
        lock.unlock()
    }

    public func prune(keeping pids: Set<Int32>) {
        lock.lock()
        entries = entries.filter { pids.contains($0.key) }
        lock.unlock()
    }

    public func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    private func same(_ entry: Entry, startedAt: Date?, path: String) -> Bool {
        switch (entry.startedAt, startedAt) {
        case let (cached?, current?):
            return abs(cached.timeIntervalSince1970 - current.timeIntervalSince1970) < 0.001
        case (nil, nil):
            return entry.path == path
        default:
            return false
        }
    }
}

public enum ProcessNaming {
    public static func annotate(
        _ samples: [ProcessSample],
        registry: ProcessAdapterRegistry = .builtIn,
        cache: ProcessPresentationCache = .shared,
        argvOfPID: @escaping (Int32) -> [String]? = ProcessArguments.argv(pid:)
    ) -> [ProcessSample] {
        cache.prune(keeping: Set(samples.map(\.pid)))
        let byPID = Dictionary(samples.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return samples.map { sample in
            guard registry.mightMatch(executablePath: sample.path) else { return sample }
            let parent = byPID[sample.ppid]
            guard let presentation = presentation(
                pid: sample.pid,
                ppid: sample.ppid,
                executablePath: sample.path,
                startedAt: sample.startedAt,
                parentPath: parent.flatMap { $0.path.isEmpty ? nil : $0.path },
                parentName: parent?.name,
                registry: registry,
                cache: cache,
                argvOfPID: argvOfPID
            ) else { return sample }
            var copy = sample
            copy.displayName = presentation.displayName
            copy.subtitle = presentation.subtitle
            return copy
        }
    }

    public static func presentation(
        pid: Int32,
        ppid: Int32,
        executablePath: String,
        startedAt: Date?,
        parentPath: String?,
        parentName: String?,
        registry: ProcessAdapterRegistry = .builtIn,
        cache: ProcessPresentationCache = .shared,
        argvOfPID: @escaping (Int32) -> [String]? = ProcessArguments.argv(pid:)
    ) -> ProcessPresentation? {
        if let cached = cache.lookup(pid: pid, startedAt: startedAt, path: executablePath) {
            return cached
        }
        guard registry.mightMatch(executablePath: executablePath) else { return nil }
        let argv = argvOfPID(pid) ?? []
        let input = ProcessAdapterInput(
            executablePath: executablePath,
            argv: argv,
            ppid: ppid,
            parentPath: parentPath,
            parentName: parentName
        )
        let presentation = registry.presentation(for: input)
        cache.store(pid: pid, startedAt: startedAt, path: executablePath, presentation: presentation)
        return presentation
    }
}
