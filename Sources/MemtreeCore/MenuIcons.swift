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
        MenuIconChoice(id: "grid", symbolName: "circle.hexagongrid.fill", label: "Grid")
    ]

    public static func resolved(_ id: String) -> MenuIconChoice {
        choices.first { $0.id == id } ?? choices[0]
    }
}

public enum SupportLink {
    /// README의 Buy me a coffee 주소와 같다.
    public static let url = URL(string: "https://buymeacoffee.com/alexkme")!
}
