import Foundation

/// What a reader got from `groups.bin`. Missing and corrupt are empty series, not errors.
public struct GroupSeriesLoad: Equatable, Sendable {
    public var series: GroupSeries?
    public var missing: Bool
    public var corrupt: Bool

    public init(series: GroupSeries?, missing: Bool, corrupt: Bool) {
        self.series = series
        self.missing = missing
        self.corrupt = corrupt
    }

    public static let missing = GroupSeriesLoad(series: nil, missing: true, corrupt: false)
}

public enum GroupSeriesFile {
    /// A missing, unreadable, or corrupt file does not throw.
    public static func load(directory: URL) -> GroupSeriesLoad {
        let url = directory.appendingPathComponent("groups.bin")
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        guard let data = try? Data(contentsOf: url), let series = GroupSeriesCodec.decode(data) else {
            return GroupSeriesLoad(series: nil, missing: false, corrupt: true)
        }
        return GroupSeriesLoad(series: series, missing: false, corrupt: false)
    }
}

/// Packed `groups.bin`. The long-lived state is the file bytes, not one object per row.
public final class GroupSeriesStore: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL?
    private var packed = Data()
    private var lastFiveMs: Int64?
    private var missing = true
    private var corrupt = false
    private var needsWrite = false

    public init(directory: URL?) {
        self.directory = directory
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("groups.bin")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let data = try? Data(contentsOf: url), let info = GroupSeriesCodec.inspect(data) else {
            missing = false
            corrupt = true
            return
        }
        packed = data
        missing = false
        corrupt = false
        lastFiveMs = info.lastFiveMs
    }

    public func isDue(nowMs: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return dueLocked(nowMs)
    }

    /// Writes the operating-point sample when five minutes have elapsed.
    /// A closer call is ignored. A failed write stays pending for `flushIfPending`.
    public func record(_ observations: [GroupObservation], nowMs: Int64) {
        lock.lock()
        defer { lock.unlock() }
        guard dueLocked(nowMs) else { return }
        let base = (!missing && !corrupt) ? packed : Data()
        guard let encoded = GroupSeriesCodec.operatingPacked(appending: observations, at: nowMs, to: base) else { return }
        packed = encoded
        missing = false
        corrupt = false
        lastFiveMs = nowMs
        needsWrite = !persistLocked(encoded)
    }

    public func flushIfPending() {
        lock.lock()
        defer { lock.unlock() }
        guard needsWrite else { return }
        needsWrite = !persistLocked(packed)
    }

    public func loadState() -> GroupSeriesLoad {
        lock.lock()
        defer { lock.unlock() }
        if corrupt {
            return GroupSeriesLoad(series: nil, missing: false, corrupt: true)
        }
        if missing {
            return .missing
        }
        guard let series = GroupSeriesCodec.decode(packed) else {
            return GroupSeriesLoad(series: nil, missing: false, corrupt: true)
        }
        return GroupSeriesLoad(series: series, missing: false, corrupt: false)
    }

    private func dueLocked(_ nowMs: Int64) -> Bool {
        guard let lastFiveMs else { return true }
        if lastFiveMs > nowMs + GroupSeriesCodec.futureSlackMs { return true }
        return nowMs - lastFiveMs >= GroupSeriesCodec.fiveMs
    }

    @discardableResult
    private func persistLocked(_ data: Data) -> Bool {
        guard let directory else { return true }
        let url = directory.appendingPathComponent("groups.bin")
        let lockURL = directory.appendingPathComponent("groups.lock")
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        let temporary = url.appendingPathExtension("tmp")
        do {
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: temporary, to: url)
            return true
        } catch {
            return false
        }
    }
}
