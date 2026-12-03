import MemtreeCore
import UserNotifications

/// Local notification for one newer release. Permission is requested by the caller,
/// never from this type's initializer.
@MainActor
final class UpdateNotifications: NSObject, UNUserNotificationCenterDelegate {
    private final class Opener: @unchecked Sendable {
        var onOpen: (@MainActor () -> Void)?
    }

    private nonisolated let opener = Opener()

    var onOpen: (@MainActor () -> Void)? {
        get { opener.onOpen }
        set { opener.onOpen = newValue }
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
    }

    func authorization() async -> UpdateNotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return Self.authorization(settings.authorizationStatus)
    }

    func request() async -> UpdateNotificationAuthorization {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            return await authorization()
        }
        return await authorization()
    }

    func queue(version: String, source: InstallSource) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = UpdateNotice.notificationTitle(version: version)
        content.body = UpdateNotice.notificationBody(source: source)
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "memtree-update-\(version)",
            content: content,
            trigger: nil
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let opener = opener
        Task { @MainActor in
            opener.onOpen?()
        }
        completionHandler()
    }

    private static func authorization(_ status: UNAuthorizationStatus) -> UpdateNotificationAuthorization {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }
}
