import Foundation

public struct AppSettings: Equatable, Sendable {
    public var showCPU: Bool
    public var refreshSeconds: Int

    public static let `default` = AppSettings(showCPU: false, refreshSeconds: 8)

    public init(showCPU: Bool, refreshSeconds: Int) {
        self.showCPU = showCPU
        self.refreshSeconds = refreshSeconds
    }

    public static func normalized(showCPU: Bool, refreshSeconds: Int) -> AppSettings {
        let seconds = [5, 8, 10].contains(refreshSeconds) ? refreshSeconds : 8
        return AppSettings(showCPU: showCPU, refreshSeconds: seconds)
    }
}

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let showCPUKey = "showCPU"
    private let refreshKey = "refreshSeconds"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        let showCPU = defaults.object(forKey: showCPUKey) as? Bool ?? false
        let refresh = defaults.object(forKey: refreshKey) as? Int ?? 8
        return AppSettings.normalized(showCPU: showCPU, refreshSeconds: refresh)
    }

    public func save(_ settings: AppSettings) {
        let normalized = AppSettings.normalized(
            showCPU: settings.showCPU,
            refreshSeconds: settings.refreshSeconds
        )
        defaults.set(normalized.showCPU, forKey: showCPUKey)
        defaults.set(normalized.refreshSeconds, forKey: refreshKey)
    }
}

public enum AppPaths {
    public static func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("memtree", isDirectory: true)
    }
}
