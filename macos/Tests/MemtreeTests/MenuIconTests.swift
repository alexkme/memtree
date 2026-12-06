import AppKit
import XCTest
@testable import MemtreeCore

@MainActor
final class MenuIconTests: XCTestCase {
    func testChoicesAreTheSharedCatalogOfTwentyFour() throws {
        let expected: [MenuIconChoice] = [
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
        XCTAssertEqual(MenuIcons.choices.count, 24)
        XCTAssertEqual(Set(MenuIcons.choices.map(\.id)).count, MenuIcons.choices.count)
        XCTAssertEqual((MenuIcons.choices.count + 5) / 6, 4)
        XCTAssertEqual(MenuIcons.choices, expected)
        for choice in MenuIcons.choices {
            XCTAssertNotNil(
                NSImage(systemSymbolName: choice.symbolName, accessibilityDescription: choice.label),
                choice.symbolName
            )
        }

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("windows/src/glyphs.h"), encoding: .utf8)
        let windows = try windowsMenuIcons(in: source)
        XCTAssertEqual(windows.map(\.id), MenuIcons.choices.map(\.id))
        XCTAssertEqual(windows.map(\.label), MenuIcons.choices.map(\.label))
    }

    private func windowsMenuIcons(in source: String) throws -> [(id: String, label: String)] {
        let pattern = #"\{L\"([^\"]+)\", L\"([^\"]+)\"\}"#
        let expression = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..., in: source)
        return expression.matches(in: source, range: range).map { match in
            let id = Range(match.range(at: 1), in: source).map { String(source[$0]) } ?? ""
            let label = Range(match.range(at: 2), in: source).map { String(source[$0]) } ?? ""
            return (id, label)
        }
    }
}
