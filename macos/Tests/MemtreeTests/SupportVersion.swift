import Foundation
@testable import MemtreeCore

enum SupportVersion {
    /// `Support/Info.plist` is the app version. Tests that mean "this build" read it from there.
    static let short: String = {
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Support/Info.plist")
        guard
            let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let version = AppVersion.value(for: "CFBundleShortVersionString", in: plist)
        else {
            return "unknown"
        }
        return version
    }()
}
