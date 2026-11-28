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

    /// `50M`처럼 이진 단위가 붙은 크기. 단위가 없으면 바이트다.
    public static func parse(_ text: String) -> UInt64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let scalars = trimmed.unicodeScalars
        var index = scalars.startIndex
        var number = ""
        while index < scalars.endIndex {
            let character = scalars[index]
            if character == "." || (character >= "0" && character <= "9") {
                number.append(Character(character))
                index = scalars.index(after: index)
            } else {
                break
            }
        }
        guard let value = Double(number), value >= 0, value.isFinite else { return nil }
        let unit = String(scalars[index...]).lowercased()
        let factor: Double
        switch unit {
        case "", "b":
            factor = 1
        case "k", "kb", "kib":
            factor = 1024
        case "m", "mb", "mib":
            factor = 1_048_576
        case "g", "gb", "gib":
            factor = 1_073_741_824
        case "t", "tb", "tib":
            factor = 1_099_511_627_776
        default:
            return nil
        }
        let bytes = value * factor
        guard bytes <= Double(UInt64.max) else { return nil }
        return UInt64(bytes.rounded())
    }
}
