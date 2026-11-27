import Foundation

public enum ElapsedFormat {
    /// 시작 시각부터 `now`까지의 경과. 시작을 모르면 "—".
    public static func string(since start: Date?, now: Date = Date()) -> String {
        guard let start else { return "—" }
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 { return "\(minutes)m" }
        return "\(seconds)s"
    }
}

public enum StatusFormat {
    public static func menuTitle(percent: Int, cpu: Double?, showCPU: Bool) -> String {
        guard showCPU, let cpu else { return "\(percent)%" }
        return "\(percent)%  \(Int(cpu.rounded()))%"
    }

    public static func tooltip(
        _ snapshot: HostSnapshot,
        previousMinute: HistorySample? = nil,
        recentFive: HistorySample? = nil
    ) -> String {
        var lines = [
            "사용 중 \(ByteFormat.string(snapshot.usedBytes)) / \(ByteFormat.string(snapshot.totalBytes)) (\(snapshot.percent)%)",
            "압력 \(snapshot.pressure.label)",
            "스왑 \(ByteFormat.string(snapshot.swapUsedBytes)) / \(ByteFormat.string(snapshot.swapTotalBytes))",
            "CPU \(cpuText(snapshot.cpuPercent))"
        ]
        var trend: [String] = []
        if let previousMinute {
            let percent = MemoryMath.percent(used: previousMinute.usedBytes, total: previousMinute.totalBytes)
            trend.append("1분 전 \(percent)%")
        }
        if let recentFive {
            let percent = MemoryMath.percent(used: recentFive.usedBytes, total: recentFive.totalBytes)
            trend.append("최근 5분 \(percent)%")
        }
        if !trend.isEmpty {
            lines.append(trend.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    public static func text(_ snapshot: HostSnapshot) -> String {
        """
        메모리  \(ByteFormat.string(snapshot.usedBytes)) / \(ByteFormat.string(snapshot.totalBytes)) (\(snapshot.percent)%)
          앱 \(ByteFormat.string(snapshot.appBytes)) · 와이어드 \(ByteFormat.string(snapshot.wiredBytes)) · 압축 \(ByteFormat.string(snapshot.compressedBytes))
        압력    \(snapshot.pressure.label)
        스왑    \(ByteFormat.string(snapshot.swapUsedBytes)) / \(ByteFormat.string(snapshot.swapTotalBytes))
        CPU     \(cpuText(snapshot.cpuPercent))
        """
    }

    public static func json(_ snapshot: HostSnapshot) -> String {
        let cpu: Any = snapshot.cpuPercent.map { NSDecimalNumber(string: String(format: "%.1f", $0)) } ?? NSNull()
        let object: [String: Any] = [
            "appBytes": snapshot.appBytes,
            "capturedAt": isoString(snapshot.capturedAt),
            "compressedBytes": snapshot.compressedBytes,
            "cpuPercent": cpu,
            "percent": snapshot.percent,
            "pressure": snapshot.pressure.rawValue,
            "swapTotalBytes": snapshot.swapTotalBytes,
            "swapUsedBytes": snapshot.swapUsedBytes,
            "totalBytes": snapshot.totalBytes,
            "usedBytes": snapshot.usedBytes,
            "wiredBytes": snapshot.wiredBytes
        ]
        return jsonString(object)
    }

    private static func cpuText(_ cpu: Double?) -> String {
        guard let cpu else { return "—" }
        return "\(Int(cpu.rounded()))%"
    }
}

public enum HistoryFormat {
    public static func text(samples: [HistorySample], bucket: HistoryBucket, limit: Int = 20) -> String {
        let title = bucket == .oneMinute ? "1분 기록" : "5분 기록"
        guard !samples.isEmpty else {
            return "\(title) 0개\n기록이 없습니다. 메뉴바 앱이 샘플을 쌓으면 여기에 표시됩니다."
        }
        let shown = samples.suffix(limit)
        var lines = ["\(title) \(samples.count)개"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        for sample in shown {
            let percent = MemoryMath.percent(used: sample.usedBytes, total: sample.totalBytes)
            let cpu = sample.cpuPercent.map { "\(Int($0.rounded()))%" } ?? "—"
            lines.append(
                "\(formatter.string(from: sample.timestamp))  \(percent)%  \(ByteFormat.string(sample.usedBytes))/\(ByteFormat.string(sample.totalBytes))  압력 \(sample.pressure.label)  스왑 \(ByteFormat.string(sample.swapUsed))/\(ByteFormat.string(sample.swapTotal))  CPU \(cpu)"
            )
        }
        return lines.joined(separator: "\n")
    }

    public static func json(samples: [HistorySample], bucket: HistoryBucket) -> String {
        let rows: [[String: Any]] = samples.map { sample in
            [
                "cpuPercent": sample.cpuPercent.map { NSDecimalNumber(string: String(format: "%.1f", $0)) } ?? NSNull(),
                "percent": MemoryMath.percent(used: sample.usedBytes, total: sample.totalBytes),
                "pressure": sample.pressure.rawValue,
                "swapTotalBytes": sample.swapTotal,
                "swapUsedBytes": sample.swapUsed,
                "timestamp": isoString(sample.timestamp),
                "totalBytes": sample.totalBytes,
                "usedBytes": sample.usedBytes
            ]
        }
        let object: [String: Any] = [
            "bucket": bucket == .oneMinute ? "1m" : "5m",
            "count": samples.count,
            "samples": rows
        ]
        return jsonString(object)
    }
}

private func isoString(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: date)
}

private func jsonString(_ object: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
          let text = String(data: data, encoding: .utf8) else {
        return "{}"
    }
    return text
}
