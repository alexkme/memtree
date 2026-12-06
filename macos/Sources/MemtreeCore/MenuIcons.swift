import Foundation

public struct MenuIconChoice: Equatable, Sendable {
    public var id: String
    public var symbolName: String
    public var label: String

    public init(id: String, symbolName: String, label: String) {
        self.id = id
        self.symbolName = symbolName
        self.label = label
    }
}

public enum MenuIcons {
    public static let defaultID = "memorychip"

    public static let choices: [MenuIconChoice] = [
        MenuIconChoice(id: "memorychip", symbolName: "memorychip", label: "Memory"),
        MenuIconChoice(id: "cpu", symbolName: "cpu", label: "CPU"),
        MenuIconChoice(id: "speedometer", symbolName: "speedometer", label: "Speedometer"),
        MenuIconChoice(id: "chart", symbolName: "chart.bar.fill", label: "Bars"),
        MenuIconChoice(id: "waveform", symbolName: "waveform.path.ecg", label: "Waveform"),
        MenuIconChoice(id: "bolt", symbolName: "bolt.fill", label: "Bolt"),
        MenuIconChoice(id: "leaf", symbolName: "leaf.fill", label: "Leaf"),
        MenuIconChoice(id: "flame", symbolName: "flame.fill", label: "Flame"),
        MenuIconChoice(id: "drop", symbolName: "drop.fill", label: "Drop"),
        MenuIconChoice(id: "heart", symbolName: "heart.fill", label: "Heart"),
        MenuIconChoice(id: "star", symbolName: "star.fill", label: "Star"),
        MenuIconChoice(id: "grid", symbolName: "circle.hexagongrid.fill", label: "Grid"),
        MenuIconChoice(id: "gauge", symbolName: "gauge", label: "Gauge"),
        MenuIconChoice(id: "chart.pie.fill", symbolName: "chart.pie.fill", label: "Pie"),
        MenuIconChoice(id: "chart.xyaxis.line", symbolName: "chart.xyaxis.line", label: "Line"),
        MenuIconChoice(id: "square.stack.3d.up.fill", symbolName: "square.stack.3d.up.fill", label: "Stack"),
        MenuIconChoice(id: "thermometer.medium", symbolName: "thermometer.medium", label: "Thermometer"),
        MenuIconChoice(id: "fan.fill", symbolName: "fan.fill", label: "Fan"),
        MenuIconChoice(id: "battery.100percent", symbolName: "battery.100percent", label: "Battery"),
        MenuIconChoice(id: "hourglass", symbolName: "hourglass", label: "Hourglass"),
        MenuIconChoice(id: "timer", symbolName: "timer", label: "Timer"),
        MenuIconChoice(id: "display", symbolName: "display", label: "Display"),
        MenuIconChoice(id: "desktopcomputer", symbolName: "desktopcomputer", label: "Desktop"),
        MenuIconChoice(id: "internaldrive", symbolName: "internaldrive", label: "Disk")
    ]

    public static func resolved(_ id: String) -> MenuIconChoice {
        choices.first { $0.id == id } ?? choices[0]
    }
}

public enum SupportLink {
    /// README의 Buy me a coffee 주소와 같다.
    public static let url = URL(string: "https://buymeacoffee.com/alexkme")!
}
