import Foundation

/// Saved order and widths for the process list. Unknown columns are dropped
/// and missing ones are appended, so an old save still lines up.
public struct ProcessListColumnLayout: Equatable, Sendable {
    public var order: [String]
    public var widths: [String: Double]

    public static let defaultWidths: [String: Double] = [
        "name": 180,
        "pid": 64,
        "user": 110,
        "memory": 120,
        "cpu": 88,
        "elapsed": 96
    ]

    public static var `default`: ProcessListColumnLayout {
        ProcessListColumnLayout(order: ProcessListColumns.identifiers, widths: defaultWidths)
    }

    public init(order: [String], widths: [String: Double]) {
        self.order = order
        self.widths = widths
    }

    public static func normalized(_ layout: ProcessListColumnLayout) -> ProcessListColumnLayout {
        let known = ProcessListColumns.identifiers
        var order = layout.order.filter { known.contains($0) }
        for id in known where !order.contains(id) {
            order.append(id)
        }
        var widths: [String: Double] = [:]
        for id in known {
            let fallback = defaultWidths[id] ?? 80
            let width = layout.widths[id] ?? fallback
            widths[id] = min(max(width.isFinite ? width : fallback, 48), 2000)
        }
        return ProcessListColumnLayout(order: order, widths: widths)
    }
}

public final class ProcessListColumnStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let orderKey = "processListColumnOrder"
    private let widthsKey = "processListColumnWidths"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func load() -> ProcessListColumnLayout {
        let order = defaults.stringArray(forKey: orderKey) ?? []
        var widths: [String: Double] = [:]
        for (key, value) in defaults.dictionary(forKey: widthsKey) ?? [:] {
            if let number = value as? NSNumber {
                widths[key] = number.doubleValue
            }
        }
        return ProcessListColumnLayout.normalized(ProcessListColumnLayout(order: order, widths: widths))
    }

    public func save(_ layout: ProcessListColumnLayout) {
        let normalized = ProcessListColumnLayout.normalized(layout)
        defaults.set(normalized.order, forKey: orderKey)
        defaults.set(normalized.widths, forKey: widthsKey)
    }
}
