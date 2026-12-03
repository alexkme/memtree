import Foundation

public enum UpdateNotificationAuthorization: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

public enum UpdateNoticeOccasion: Equatable, Sendable {
    /// Stored pending update, restored when the app launches.
    case launch
    /// The daily check just found a release.
    case automaticCheck
    /// The user turned "Notify when available" on.
    case toggleEnabled
    /// A manual check, or the update menu item, already showed the guide.
    case manualGuideShown
}

public enum UpdateNoticeAction: Equatable, Sendable {
    case none
    /// Ask for alert and sound. `askedVersion` is stored so the same release does not prompt again.
    case requestPermission(askedVersion: String?)
    /// Permission is denied. Do not ask again and do not remember the release.
    case denied
    /// Queue a system notification. Remember the version only after the queue succeeds.
    case queue(version: String)
    /// The guide was shown. Remember the version without a system notification.
    case recordShown(version: String)
}

public struct UpdateNoticeRequest: Equatable, Sendable {
    public var installed: String
    public var latest: String?
    public var lastNotified: String?
    public var checksEnabled: Bool
    public var notifyEnabled: Bool
    public var permission: UpdateNotificationAuthorization
    public var occasion: UpdateNoticeOccasion
    public var permissionAskedVersion: String?

    public init(
        installed: String,
        latest: String?,
        lastNotified: String?,
        checksEnabled: Bool,
        notifyEnabled: Bool,
        permission: UpdateNotificationAuthorization,
        occasion: UpdateNoticeOccasion,
        permissionAskedVersion: String?
    ) {
        self.installed = installed
        self.latest = latest
        self.lastNotified = lastNotified
        self.checksEnabled = checksEnabled
        self.notifyEnabled = notifyEnabled
        self.permission = permission
        self.occasion = occasion
        self.permissionAskedVersion = permissionAskedVersion
    }
}

public enum UpdateNotice {
    public static func decide(_ request: UpdateNoticeRequest) -> UpdateNoticeAction {
        let pending = unseenVersion(installed: request.installed, latest: request.latest, lastNotified: request.lastNotified)
        if request.occasion == .manualGuideShown {
            if let pending {
                return .recordShown(version: pending)
            }
            return .none
        }
        if request.occasion == .toggleEnabled {
            if request.permission == .notDetermined {
                return .requestPermission(askedVersion: pending)
            }
            if request.permission == .denied {
                return .denied
            }
        }
        guard request.checksEnabled, request.notifyEnabled, let pending else {
            return .none
        }
        switch request.permission {
        case .authorized:
            return .queue(version: pending)
        case .denied:
            return .denied
        case .notDetermined:
            if let asked = request.permissionAskedVersion, sameVersion(asked, pending) {
                return .none
            }
            return .requestPermission(askedVersion: pending)
        }
    }

    /// The decision after a permission prompt returns. A second prompt is not started.
    public static func followUp(
        _ request: UpdateNoticeRequest,
        permission: UpdateNotificationAuthorization
    ) -> UpdateNoticeAction {
        let first = decide(request)
        var next = request
        next.permission = permission
        if case .requestPermission(let asked) = first {
            next.permissionAskedVersion = asked ?? request.permissionAskedVersion
        }
        let action = decide(next)
        if case .requestPermission = action {
            return .none
        }
        return action
    }

    public static func versionToRemember(_ action: UpdateNoticeAction, queued: Bool) -> String? {
        switch action {
        case .queue(let version):
            return queued ? version : nil
        case .recordShown(let version):
            return version
        case .none, .requestPermission, .denied:
            return nil
        }
    }

    public static func settingsHint(notifyEnabled: Bool, permission: UpdateNotificationAuthorization) -> String? {
        guard notifyEnabled, permission == .denied else { return nil }
        return "Allow memtree in System Settings > Notifications."
    }

    public static func notificationTitle(version: String) -> String {
        "memtree \(version) is available"
    }

    public static func notificationBody(source: InstallSource) -> String {
        switch source {
        case .homebrew:
            return "Run \(UpdateConfig.brewUpgradeCommand) in Terminal."
        case .other:
            return "Download Memtree.app.zip from the release page."
        }
    }

    private static func unseenVersion(installed: String, latest: String?, lastNotified: String?) -> String? {
        guard let latest,
              let installedVersion = SemanticVersion(installed),
              let latestVersion = SemanticVersion(latest),
              latestVersion > installedVersion else {
            return nil
        }
        if let lastNotified, let told = SemanticVersion(lastNotified), told == latestVersion {
            return nil
        }
        return latest
    }

    private static func sameVersion(_ left: String, _ right: String) -> Bool {
        guard let lhs = SemanticVersion(left), let rhs = SemanticVersion(right) else { return false }
        return lhs == rhs
    }
}
