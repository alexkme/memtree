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
    public var checkForUpdates: Bool
    /// One system notification per newer release. Quiet when the daily check is off.
    public var notifyWhenAvailable: Bool
    /// Drill, back, and refresh. Reduce Motion turns the move off without changing this.
    public var animateTreemap: Bool
    public var treemapPalette: String
    public var treemapColorMode: String

    public static let `default` = AppSettings(
        showCPU: false,
        refreshSeconds: 8,
        areaExponent: TreemapScale.exponent,
        showMenuIcon: true,
        menuIcon: MenuIcons.defaultID,
        pageSize: TreemapPaging.pageSize,
        dynamicPageCount: false,
        pageCoefficient: TreemapCount.coefficient,
        checkForUpdates: true,
        notifyWhenAvailable: true,
        animateTreemap: true,
        treemapPalette: TreemapPalette.current.id,
        treemapColorMode: TreemapColorMode.category.rawValue
    )

    public init(
        showCPU: Bool,
        refreshSeconds: Int,
        areaExponent: Double = TreemapScale.exponent,
        showMenuIcon: Bool = true,
        menuIcon: String = MenuIcons.defaultID,
        pageSize: Int = TreemapPaging.pageSize,
        dynamicPageCount: Bool = false,
        pageCoefficient: Double = TreemapCount.coefficient,
        checkForUpdates: Bool = true,
        notifyWhenAvailable: Bool = true,
        animateTreemap: Bool = true,
        treemapPalette: String = TreemapPalette.current.id,
        treemapColorMode: String = TreemapColorMode.category.rawValue
    ) {
        self.showCPU = showCPU
        self.refreshSeconds = refreshSeconds
        self.areaExponent = areaExponent
        self.showMenuIcon = showMenuIcon
        self.menuIcon = menuIcon
        self.pageSize = pageSize
        self.dynamicPageCount = dynamicPageCount
        self.pageCoefficient = pageCoefficient
        self.checkForUpdates = checkForUpdates
        self.notifyWhenAvailable = notifyWhenAvailable
        self.animateTreemap = animateTreemap
        self.treemapPalette = treemapPalette
        self.treemapColorMode = treemapColorMode
    }

    public static func normalized(
        showCPU: Bool,
        refreshSeconds: Int,
        areaExponent: Double = TreemapScale.exponent,
        showMenuIcon: Bool = true,
        menuIcon: String = MenuIcons.defaultID,
        pageSize: Int = TreemapPaging.pageSize,
        dynamicPageCount: Bool = false,
        pageCoefficient: Double = TreemapCount.coefficient,
        checkForUpdates: Bool = true,
        notifyWhenAvailable: Bool = true,
        animateTreemap: Bool = true,
        treemapPalette: String = TreemapPalette.current.id,
        treemapColorMode: String = TreemapColorMode.category.rawValue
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
            pageCoefficient: TreemapCount.clampedCoefficient(pageCoefficient),
            checkForUpdates: checkForUpdates,
            notifyWhenAvailable: notifyWhenAvailable,
            animateTreemap: animateTreemap,
            treemapPalette: TreemapPalette.resolved(treemapPalette).id,
            treemapColorMode: TreemapColorMode.resolved(treemapColorMode).rawValue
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
    private let updatesKey = "checkForUpdates"
    private let notifyKey = "notifyWhenAvailable"
    private let animateKey = "animateTreemap"
    private let paletteKey = "treemapPalette"
    private let colorModeKey = "treemapColorMode"
    private let watchKey = "groupWatches"
    private let hotKeyCodeKey = "treemapHotKeyCode"
    private let hotKeyModifiersKey = "treemapHotKeyModifiers"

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
        let updates = defaults.object(forKey: updatesKey) as? Bool ?? true
        let notify = defaults.object(forKey: notifyKey) as? Bool ?? true
        let animate = defaults.object(forKey: animateKey) as? Bool ?? true
        let palette = defaults.string(forKey: paletteKey) ?? TreemapPalette.current.id
        let colorMode = defaults.string(forKey: colorModeKey) ?? TreemapColorMode.category.rawValue
        return AppSettings.normalized(
            showCPU: showCPU,
            refreshSeconds: refresh,
            areaExponent: exponent,
            showMenuIcon: showIcon,
            menuIcon: icon,
            pageSize: pageSize,
            dynamicPageCount: dynamic,
            pageCoefficient: coefficient,
            checkForUpdates: updates,
            notifyWhenAvailable: notify,
            animateTreemap: animate,
            treemapPalette: palette,
            treemapColorMode: colorMode
        )
    }

    public func loadWatches() -> [GroupWatch] {
        GroupWatchList.decode(defaults.array(forKey: watchKey))
    }

    public func saveWatches(_ list: [GroupWatch]) {
        defaults.set(GroupWatchList.encode(list), forKey: watchKey)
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
            pageCoefficient: settings.pageCoefficient,
            checkForUpdates: settings.checkForUpdates,
            notifyWhenAvailable: settings.notifyWhenAvailable,
            animateTreemap: settings.animateTreemap,
            treemapPalette: settings.treemapPalette,
            treemapColorMode: settings.treemapColorMode
        )
        defaults.set(normalized.showCPU, forKey: showCPUKey)
        defaults.set(normalized.refreshSeconds, forKey: refreshKey)
        defaults.set(normalized.areaExponent, forKey: exponentKey)
        defaults.set(normalized.showMenuIcon, forKey: showIconKey)
        defaults.set(normalized.menuIcon, forKey: iconKey)
        defaults.set(normalized.pageSize, forKey: pageSizeKey)
        defaults.set(normalized.dynamicPageCount, forKey: dynamicPageKey)
        defaults.set(normalized.pageCoefficient, forKey: coefficientKey)
        defaults.set(normalized.checkForUpdates, forKey: updatesKey)
        defaults.set(normalized.notifyWhenAvailable, forKey: notifyKey)
        defaults.set(normalized.animateTreemap, forKey: animateKey)
        defaults.set(normalized.treemapPalette, forKey: paletteKey)
        defaults.set(normalized.treemapColorMode, forKey: colorModeKey)
    }

    /// Nil when the user has not chosen a shortcut, or has cleared it.
    public func loadTreemapHotKey() -> HotKeyCombo? {
        guard let code = defaults.object(forKey: hotKeyCodeKey) as? Int,
              let modifiers = defaults.object(forKey: hotKeyModifiersKey) as? Int else { return nil }
        let combo = HotKeyCombo(keyCode: UInt16(clamping: code), modifiers: HotKeyModifiers(rawValue: UInt32(modifiers)))
        guard !combo.modifiers.isEmpty else { return nil }
        return combo
    }

    public func saveTreemapHotKey(_ combo: HotKeyCombo?) {
        guard let combo, !combo.modifiers.isEmpty else {
            defaults.removeObject(forKey: hotKeyCodeKey)
            defaults.removeObject(forKey: hotKeyModifiersKey)
            return
        }
        defaults.set(Int(combo.keyCode), forKey: hotKeyCodeKey)
        defaults.set(Int(combo.modifiers.rawValue), forKey: hotKeyModifiersKey)
    }
}

public enum AppPaths {
    public static func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("memtree", isDirectory: true)
    }
}
