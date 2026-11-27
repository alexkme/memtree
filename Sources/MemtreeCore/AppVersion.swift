import Foundation

/// The version comes from `Support/Info.plist` and nowhere else.
/// Inside Memtree.app it is read from the bundle. For a bare executable the same
/// plist is embedded at link time (see Package.swift), so `memtree --version`
/// reports the same value either way.
public enum AppVersion {
    public static let unknown = "unknown"

    public static var current: String {
        value(for: "CFBundleShortVersionString", in: Bundle.main.infoDictionary) ?? unknown
    }

    public static var build: String {
        value(for: "CFBundleVersion", in: Bundle.main.infoDictionary) ?? unknown
    }

    /// "0.1.0 (1)"
    public static var display: String {
        display(version: current, build: build)
    }

    public static func display(version: String, build: String) -> String {
        "\(version) (\(build))"
    }

    public static func value(for key: String, in info: [String: Any]?) -> String? {
        guard let text = info?[key] as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
