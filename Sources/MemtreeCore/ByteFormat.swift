import Foundation

public enum ByteFormat {
    public static func string(_ bytes: UInt64) -> String {
        let gibibyte: Double = 1_073_741_824
        let mebibyte: Double = 1_048_576
        if bytes >= 1_073_741_824 {
            return trim(Double(bytes) / gibibyte, unit: "GB")
        }
        if bytes >= 1_048_576 {
            return trim(Double(bytes) / mebibyte, unit: "MB")
        }
        if bytes >= 1024 {
            return trim(Double(bytes) / 1024, unit: "KB")
        }
        return "\(bytes)B"
    }

    private static func trim(_ value: Double, unit: String) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.001 {
            return "\(Int(rounded.rounded()))\(unit)"
        }
        return String(format: "%.1f%@", rounded, unit)
    }
}
