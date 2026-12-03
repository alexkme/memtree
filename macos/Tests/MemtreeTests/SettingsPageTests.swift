import AppKit
import XCTest
@testable import MemtreeCore

@MainActor
final class SettingsPageTests: XCTestCase {
    func testAreaControlRunsOppositeToTheExponent() {
        XCTAssertEqual(TreemapScale.controlValue(forExponent: 1.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.controlValue(forExponent: 0.5), 1.0, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.controlValue(forExponent: 0.85), 0.65, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.exponent(forControlValue: 0.5), 1.0, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.exponent(forControlValue: 1.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.exponent(forControlValue: 0.65), 0.85, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.exponent(forControlValue: 2.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(TreemapScale.exponent(forControlValue: .nan), TreemapScale.exponent, accuracy: 1e-9)
        for step in 0...50 {
            let exponent = 0.5 + Double(step) / 100
            let back = TreemapScale.exponent(forControlValue: TreemapScale.controlValue(forExponent: exponent))
            XCTAssertEqual(back, exponent, accuracy: 1e-9)
        }
    }

    func testEveryShippedPaletteHasASummary() {
        for palette in TreemapPalette.shipped {
            XCTAssertFalse((TreemapPalette.summary(for: palette.id) ?? "").isEmpty, palette.id)
        }
        XCTAssertEqual(TreemapPalette.summary(for: "cvd"), "Color-vision friendly, based on Okabe\u{2013}Ito.")
        XCTAssertNil(TreemapPalette.summary(for: "nope"))
    }

    func testAboutText() {
        XCTAssertEqual(
            SettingsAbout.intro,
            "A tiny macOS menu bar memory and CPU monitor, with a per-app treemap and a scriptable CLI."
        )
        XCTAssertEqual(SettingsAbout.versionLine(version: "0.1.2", build: "3"), "Version 0.1.2 (3)")
    }

    func testShortPageStartsAtTheTop() {
        let label = NSTextField(labelWithString: "Short page")
        let stack = NSStackView(views: [label])
        stack.orientation = .vertical
        stack.alignment = .leading
        let scroll = SettingsPage.scroll(stack)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        guard let content = window.contentView else { return XCTFail("no content view") }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        content.layoutSubtreeIfNeeded()
        let frame = stack.convert(stack.bounds, to: content)
        // Content view is not flipped: its top edge is at maxY.
        XCTAssertEqual(content.bounds.maxY - frame.maxY, 16, accuracy: 1.5)
        XCTAssertGreaterThan(frame.minY, content.bounds.height / 2)
    }
}
