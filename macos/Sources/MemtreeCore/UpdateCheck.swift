import Foundation

/// Version check against GitHub Releases. It only reads; it never downloads or
/// replaces anything.
public enum UpdateConfig {
    public static let repository = "alexkme/memtree"
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/alexkme/memtree/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/alexkme/memtree/releases")!
    public static let brewUpgradeCommand = "brew upgrade alexkme/tap/memtree"
    /// Only links under this prefix are ever opened from a response.
    public static let trustedLinkPrefix = "https://github.com/alexkme/memtree/"
    /// Test hook: point the CLI at another URL (for example a file:// fixture).
    public static let endpointEnvironmentKey = "MEMTREE_UPDATE_URL"
    public static let interval: TimeInterval = 24 * 60 * 60
    public static let retryInterval: TimeInterval = 6 * 60 * 60
    public static let requestTimeout: TimeInterval = 15
}

public struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    /// Accepts "1.2.3", "v1.2.3", and "1.2". A "-beta" or "+build" suffix is ignored.
    public init?(_ text: String) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if let cut = value.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            value = String(value[..<cut])
        }
        let pieces = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count) else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.allSatisfy(\.isASCII), let number = Int(piece), number >= 0 else {
                return nil
            }
            numbers.append(number)
        }
        parts = numbers
    }

    public var description: String {
        parts.map(String.init).joined(separator: ".")
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        for index in 0..<count {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

public enum UpdateStatus: Equatable, Sendable {
    case upToDate(latest: String)
    case available(latest: String, url: URL)
    case noRelease
    case failed(String)
}

public struct UpdateResponse: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// A blocking fetch. The GUI calls it off the main thread.
public typealias UpdateFetch = @Sendable (URL) -> Result<UpdateResponse, Error>

public enum InstallSource: Equatable, Sendable {
    case homebrew
    case other

    /// `path` should already have symlinks resolved.
    public static func detect(executablePath: String) -> InstallSource {
        executablePath.contains("/Cellar/memtree/") ? .homebrew : .other
    }

    public static func current() -> InstallSource {
        let url = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        return detect(executablePath: url.resolvingSymlinksInPath().path)
    }
}

public enum UpdateChecker {
    public static func endpoint(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let text = environment[UpdateConfig.endpointEnvironmentKey],
           let url = URL(string: text), url.scheme != nil {
            return url
        }
        return UpdateConfig.latestReleaseAPI
    }

    public static func check(
        current: String = AppVersion.current,
        endpoint: URL = UpdateChecker.endpoint(),
        fetch: UpdateFetch = UpdateChecker.liveFetch
    ) -> UpdateStatus {
        evaluate(current: current, response: fetch(endpoint))
    }

    public static func evaluate(current: String, response: Result<UpdateResponse, Error>) -> UpdateStatus {
        guard let installed = SemanticVersion(current) else {
            return .failed("The installed version (\(current)) is not a release version.")
        }
        let reply: UpdateResponse
        switch response {
        case .failure(let error):
            return .failed(error.localizedDescription)
        case .success(let value):
            reply = value
        }
        switch reply.status {
        case 200:
            break
        case 404:
            return .noRelease
        case 403, 429:
            return .failed("GitHub is rate limiting requests. Try again later.")
        default:
            return .failed("GitHub returned HTTP \(reply.status).")
        }
        guard let object = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let latest = SemanticVersion(tag) else {
            return .failed("The release reply was not understood.")
        }
        if latest > installed {
            return .available(latest: latest.description, url: safeLink(object["html_url"] as? String))
        }
        return .upToDate(latest: latest.description)
    }

    static func safeLink(_ text: String?) -> URL {
        if let text, text.hasPrefix(UpdateConfig.trustedLinkPrefix), let url = URL(string: text) {
            return url
        }
        return UpdateConfig.releasesPage
    }

    public static let liveFetch: UpdateFetch = { url in
        let box = FetchBox()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = UpdateConfig.requestTimeout
        configuration.timeoutIntervalForResource = UpdateConfig.requestTimeout * 2
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("memtree/\(AppVersion.current)", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                box.finish(.failure(error))
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                box.finish(.success(UpdateResponse(status: status, body: data ?? Data())))
            }
        }
        task.resume()
        let result = box.wait()
        session.finishTasksAndInvalidate()
        return result
    }
}

private final class FetchBox: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: Result<UpdateResponse, Error>?

    func finish(_ value: Result<UpdateResponse, Error>) {
        lock.lock()
        result = value
        lock.unlock()
        semaphore.signal()
    }

    func wait() -> Result<UpdateResponse, Error> {
        semaphore.wait()
        lock.lock()
        defer { lock.unlock() }
        return result ?? .failure(URLError(.unknown))
    }
}

/// Remembers when the last check ran and what it found, so the menu can show a
/// known update right after launch without touching the network.
public final class UpdateState: @unchecked Sendable {
    private let defaults: UserDefaults
    private let lastCheckKey = "updateLastCheck"
    private let lastAttemptKey = "updateLastAttempt"
    private let latestKey = "updateLatestVersion"
    private let urlKey = "updateLatestURL"
    private let notifiedKey = "updateLastNotifiedVersion"
    private let askedKey = "updatePermissionAskedVersion"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public var lastNotifiedVersion: String? {
        storedVersion(notifiedKey)
    }

    public func rememberNotified(version: String) {
        defaults.set(version, forKey: notifiedKey)
    }

    public var permissionAskedVersion: String? {
        storedVersion(askedKey)
    }

    public func rememberPermissionAsked(version: String) {
        defaults.set(version, forKey: askedKey)
    }

    public var lastCheck: Date? {
        (defaults.object(forKey: lastCheckKey) as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    public func record(_ status: UpdateStatus, at date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey: lastAttemptKey)
        switch status {
        case .failed:
            return
        case .noRelease, .upToDate:
            defaults.removeObject(forKey: latestKey)
            defaults.removeObject(forKey: urlKey)
        case .available(let latest, let url):
            defaults.set(latest, forKey: latestKey)
            defaults.set(url.absoluteString, forKey: urlKey)
        }
        defaults.set(date.timeIntervalSince1970, forKey: lastCheckKey)
    }

    /// A previously found update that is still newer than the running version.
    public func pending(current: String) -> (version: String, url: URL)? {
        guard let installed = SemanticVersion(current),
              let text = defaults.string(forKey: latestKey),
              let latest = SemanticVersion(text), latest > installed else {
            return nil
        }
        return (latest.description, UpdateChecker.safeLink(defaults.string(forKey: urlKey)))
    }

    /// When the next automatic check should run. A failure is retried sooner than a success.
    public func nextCheck(now: Date) -> Date {
        let attempt = (defaults.object(forKey: lastAttemptKey) as? Double).map { Date(timeIntervalSince1970: $0) }
        var due = now
        if let last = lastCheck, last <= now {
            due = max(due, last.addingTimeInterval(UpdateConfig.interval))
        }
        if let attempt, attempt <= now {
            due = max(due, attempt.addingTimeInterval(UpdateConfig.retryInterval))
        }
        return due
    }

    private func storedVersion(_ key: String) -> String? {
        guard let text = defaults.string(forKey: key), !text.isEmpty else { return nil }
        return text
    }
}

public enum UpdateFormat {
    public static func text(current: String, status: UpdateStatus, source: InstallSource) -> String {
        switch status {
        case .upToDate:
            return "memtree \(current) is up to date."
        case .noRelease:
            return "No release has been published yet. memtree \(current) is the version you have."
        case .available(let latest, let url):
            var lines = ["Update available: \(latest) (installed \(current))", url.absoluteString]
            switch source {
            case .homebrew:
                lines.append("Upgrade with: \(UpdateConfig.brewUpgradeCommand)")
            case .other:
                lines.append("Download Memtree.app.zip from that page, or pull and rebuild from source.")
            }
            return lines.joined(separator: "\n")
        case .failed(let reason):
            return "Couldn't check for updates: \(reason)"
        }
    }

    public static func json(
        current: String,
        status: UpdateStatus,
        source: InstallSource,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        if case .failed = status {
            return CLIJSON.failure(
                command: "update-check",
                code: CLIJSON.network,
                message: text(current: current, status: status, source: source),
                toolVersion: toolVersion,
                now: now
            )
        }
        var data: [String: Any] = [
            "current": current,
            "install": source == .homebrew ? "homebrew" : "other"
        ]
        switch status {
        case .upToDate(let latest):
            data["status"] = "up_to_date"
            data["latest"] = latest
        case .noRelease:
            data["status"] = "no_release"
        case .available(let latest, let url):
            data["status"] = "update_available"
            data["latest"] = latest
            data["url"] = url.absoluteString
            if source == .homebrew {
                data["upgrade"] = UpdateConfig.brewUpgradeCommand
            }
        case .failed:
            break
        }
        return CLIJSON.success(command: "update-check", data: data, toolVersion: toolVersion, now: now)
    }

    /// 0 up to date or nothing published, 1 update available, 3 the check failed.
    public static func exitCode(_ status: UpdateStatus) -> Int32 {
        switch status {
        case .upToDate, .noRelease: return 0
        case .available: return 1
        case .failed: return 3
        }
    }
}
