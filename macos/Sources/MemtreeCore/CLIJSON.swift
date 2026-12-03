import Foundation

public enum CLIDefaults {
    public static let topCount = 20
    public static let historyCount = 60
    public static let findCount = 20
    public static let diffCount = 20
    public static let leakCount = 10
    public static let spikeCount = 10
    public static let diffSince: TimeInterval = 3_600
    public static let daySince: TimeInterval = 86_400
}

public enum CLIJSON {
    public static let schemaVersion = 1
    public static let platform = "macos"
    public static let memoryMetric = "phys_footprint"
    public static let usedMetric = "app_wired_compressed"

    public static let usage = "usage"
    public static let notFound = "not_found"
    public static let ambiguous = "ambiguous"
    public static let unavailable = "unavailable"
    public static let io = "io"
    public static let network = "network"
    public static let internalError = "internal"

    public static func success(
        command: String,
        data: [String: Any],
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        encode(command: command, ok: true, data: data, error: nil, toolVersion: toolVersion, now: now)
    }

    public static func failure(
        command: String,
        code: String,
        message: String,
        toolVersion: String = AppVersion.current,
        now: Date = Date()
    ) -> String {
        encode(
            command: command,
            ok: false,
            data: nil,
            error: ["code": code, "message": message],
            toolVersion: toolVersion,
            now: now
        )
    }

    public static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// One decimal place, or null when the rate was not measured.
    public static func decimal(_ value: Double?) -> Any {
        guard let value else { return NSNull() }
        return NSDecimalNumber(string: String(format: "%.1f", value))
    }

    public static func bytes(_ value: UInt64?) -> Any {
        value.map { NSNumber(value: $0) } ?? NSNull()
    }

    private static func encode(
        command: String,
        ok: Bool,
        data: [String: Any]?,
        error: [String: String]?,
        toolVersion: String,
        now: Date
    ) -> String {
        var object: [String: Any] = [
            "command": command,
            "generated_at": iso(now),
            "ok": ok,
            "platform": platform,
            "schema_version": schemaVersion,
            "tool_version": toolVersion
        ]
        if ok, let data {
            object["data"] = data
        }
        if let error {
            object["error"] = error
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: encoded, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}
