import Foundation

public struct AppSettings: Equatable, Sendable {
    public var showCPU: Bool
    public var refreshSeconds: Int
    public var areaExponent: Double
    public var showMenuIcon: Bool
    public var menuIcon: String
    public var pageSize: Int
    public var dynamicPageCount: Bool
    public var pageCoefficient: Double

    public static let `default` = AppSettings(
        showCPU: false,
        refreshSeconds: 8,
        areaExponent: TreemapScale.exponent,
        showMenuIcon: true,
        menuIcon: MenuIcons.defaultID,
        pageSize: TreemapPaging.pageSize,
        dynamicPageCount: false,
        pageCoefficient: TreemapCount.coefficient
    )

    public init(
        showCPU: Bool,
        refreshSeconds: Int,
        areaExponent: Double = TreemapScale.exponent,
        showMenuIcon: Bool = true,
        menuIcon: String = MenuIcons.defaultID,
        pageSize: Int = TreemapPaging.pageSize,
        dynamicPageCount: Bool = false,
        pageCoefficient: Double = TreemapCount.coefficient
    ) {
        self.showCPU = showCPU
        self.refreshSeconds = refreshSeconds
        self.areaExponent = areaExponent
        self.showMenuIcon = showMenuIcon
        self.menuIcon = menuIcon
        self.pageSize = pageSize
        self.dynamicPageCount = dynamicPageCount
        self.pageCoefficient = pageCoefficient
    }

    public static func normalized(
        showCPU: Bool,
        refreshSeconds: Int,
        areaExponent: Double = TreemapScale.exponent,
        showMenuIcon: Bool = true,
        menuIcon: String = MenuIcons.defaultID,
        pageSize: Int = TreemapPaging.pageSize,
        dynamicPageCount: Bool = false,
        pageCoefficient: Double = TreemapCount.coefficient
    ) -> AppSettings {
        let seconds = [5, 8, 10].contains(refreshSeconds) ? refreshSeconds : 8
        return AppSettings(
            showCPU: showCPU,
            refreshSeconds: seconds,
            areaExponent: TreemapScale.clamped(areaExponent),
            showMenuIcon: showMenuIcon,
            menuIcon: MenuIcons.resolved(menuIcon).id,
            pageSize: TreemapPaging.normalizedPageSize(pageSize),
            dynamicPageCount: dynamicPageCount,
            pageCoefficient: TreemapCount.clampedCoefficient(pageCoefficient)
        )
    }
}

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let showCPUKey = "showCPU"
    private let refreshKey = "refreshSeconds"
    private let exponentKey = "areaExponent"
    private let showIconKey = "showMenuIcon"
    private let iconKey = "menuIcon"
    private let pageSizeKey = "pageSize"
    private let dynamicPageKey = "dynamicPageCount"
    private let coefficientKey = "pageCoefficient"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        let showCPU = defaults.object(forKey: showCPUKey) as? Bool ?? false
        let refresh = defaults.object(forKey: refreshKey) as? Int ?? 8
        let exponent = defaults.object(forKey: exponentKey) as? Double ?? TreemapScale.exponent
        let showIcon = defaults.object(forKey: showIconKey) as? Bool ?? true
        let icon = defaults.string(forKey: iconKey) ?? MenuIcons.defaultID
        let pageSize = defaults.object(forKey: pageSizeKey) as? Int ?? TreemapPaging.pageSize
        let dynamic = defaults.object(forKey: dynamicPageKey) as? Bool ?? false
        let coefficient = defaults.object(forKey: coefficientKey) as? Double ?? TreemapCount.coefficient
        return AppSettings.normalized(
            showCPU: showCPU,
            refreshSeconds: refresh,
            areaExponent: exponent,
            showMenuIcon: showIcon,
            menuIcon: icon,
            pageSize: pageSize,
            dynamicPageCount: dynamic,
            pageCoefficient: coefficient
        )
    }

    public func save(_ settings: AppSettings) {
        let normalized = AppSettings.normalized(
            showCPU: settings.showCPU,
            refreshSeconds: settings.refreshSeconds,
            areaExponent: settings.areaExponent,
            showMenuIcon: settings.showMenuIcon,
            menuIcon: settings.menuIcon,
            pageSize: settings.pageSize,
            dynamicPageCount: settings.dynamicPageCount,
            pageCoefficient: settings.pageCoefficient
        )
        defaults.set(normalized.showCPU, forKey: showCPUKey)
        defaults.set(normalized.refreshSeconds, forKey: refreshKey)
        defaults.set(normalized.areaExponent, forKey: exponentKey)
        defaults.set(normalized.showMenuIcon, forKey: showIconKey)
        defaults.set(normalized.menuIcon, forKey: iconKey)
        defaults.set(normalized.pageSize, forKey: pageSizeKey)
        defaults.set(normalized.dynamicPageCount, forKey: dynamicPageKey)
        defaults.set(normalized.pageCoefficient, forKey: coefficientKey)
    }
}

public enum AppPaths {
    public static func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("memtree", isDirectory: true)
    }
}
