import AppKit
import XCTest
@testable import MemtreeCore

@MainActor
final class ProcessInspectorTabLayoutTests: XCTestCase {
    private let memoryRows = [
        "Memory:", "Real Memory Size:", "Virtual Memory Size:", "Shared Memory Size:", "Private Memory Size:"
    ]
    private let statisticsLeft = [
        "Threads:", "Ports:", "CPU Time:", "Context Switches:", "Faults:", "Assertions:"
    ]
    private let statisticsRight = [
        "Page Ins:", "Mach Messages In:", "Mach Messages Out:", "Mach System Calls:", "Unix System Calls:"
    ]

    func testTabRowsStayInsideTheBoxAndStartAtTheTopLeadingCorner() {
        let pages = ProcessInspectorTabs()
        pages.set(.real, "1.25 GB")
        pages.set(.threads, "12")
        pages.set(.pageIns, "340")
        let window = host(pages, size: NSSize(width: 560, height: 460))
        checkMemory(pages, in: window)
        checkStatistics(pages, in: window)
        checkFiles(pages, in: window)

        window.setContentSize(NSSize(width: 720, height: 640))
        checkMemory(pages, in: window)
        checkStatistics(pages, in: window)
        checkFiles(pages, in: window)

        window.setContentSize(NSSize(width: 500, height: 400))
        checkMemory(pages, in: window)
        checkStatistics(pages, in: window)
        checkFiles(pages, in: window)
    }

    private func host(_ pages: ProcessInspectorTabs, size: NSSize) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let content = window.contentView!
        let header = NSTextField(labelWithString: "Executable Path:")
        let tabs = NSSegmentedControl(
            labels: ["Memory", "Statistics", "Open Files and Ports"],
            trackingMode: .selectOne, target: nil, action: nil
        )
        let quit = NSButton(title: "Quit", target: nil, action: nil)
        pages.box.setContentHuggingPriority(.defaultLow, for: .vertical)
        let stack = NSStackView(views: [header, tabs, pages.box, quit])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.required, for: .vertical)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            pages.box.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            pages.box.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            pages.box.heightAnchor.constraint(greaterThanOrEqualToConstant: 200)
        ])
        layout(window)
        return window
    }

    private func checkMemory(_ pages: ProcessInspectorTabs, in window: NSWindow) {
        select(0, pages, in: window)
        let area = contentArea(pages.box, in: window)
        let frames = memoryRows.map { frame(of: $0, in: pages, window: window) }
        for (title, row) in zip(memoryRows, frames) {
            assertInside(row, of: title, area: area)
        }
        let top = frames[0]
        XCTAssertLessThanOrEqual(area.maxY - top.maxY, 28, "Memory row sits at the top of the tab box, frame \(top) area \(area)")
        XCTAssertLessThanOrEqual(frames.last!.minX, area.minX + 20, "longest memory label starts at the leading edge")
        XCTAssertEqual(frames[0].maxX, frames[1].maxX, accuracy: 1, "memory labels are trailing-aligned")
        let value = valueFrame(beside: "Real Memory Size:", in: pages, window: window)
        XCTAssertGreaterThanOrEqual(value.minX, frames[1].maxX - 1)
        XCTAssertEqual(value.minX, valueFrame(beside: "Memory:", in: pages, window: window).minX, accuracy: 1)
        assertInside(value, of: "Real Memory Size value", area: area)
        XCTAssertGreaterThan(frames[0].minY, frames[1].minY, "rows run downward from the top")
    }

    private func checkStatistics(_ pages: ProcessInspectorTabs, in window: NSWindow) {
        select(1, pages, in: window)
        let area = contentArea(pages.box, in: window)
        let left = statisticsLeft.map { frame(of: $0, in: pages, window: window) }
        let right = statisticsRight.map { frame(of: $0, in: pages, window: window) }
        for (title, row) in Array(zip(statisticsLeft, left)) + Array(zip(statisticsRight, right)) {
            assertInside(row, of: title, area: area)
        }
        XCTAssertEqual(left[0].maxY, right[0].maxY, accuracy: 1, "statistics columns share the top line")
        XCTAssertLessThanOrEqual(area.maxY - left[0].maxY, 28, "statistics start at the top, area \(area)")
        XCTAssertLessThanOrEqual(left.map(\.minX).min()!, area.minX + 20, "left statistics column starts at the leading edge")
        XCTAssertGreaterThan(right[0].minX, left[0].maxX, "Page Ins is the right column")
        XCTAssertEqual(left[0].maxX, left[3].maxX, accuracy: 1, "left labels are trailing-aligned")
        XCTAssertEqual(right[0].maxX, right[2].maxX, accuracy: 1, "right labels are trailing-aligned")
    }

    private func checkFiles(_ pages: ProcessInspectorTabs, in window: NSWindow) {
        let text = "    3  /tmp/memtree-layout.txt\n    4  TCP 127.0.0.1:9 (LISTEN)"
        pages.filesText.string = text
        select(2, pages, in: window)
        let area = contentArea(pages.box, in: window)
        let scroll = pages.filesText.enclosingScrollView!
        let scrollFrame = frame(scroll, in: window)
        XCTAssertGreaterThan(scrollFrame.width, area.width - 4, "open files scroll view fills the tab width \(scrollFrame) area \(area)")
        XCTAssertGreaterThan(scrollFrame.height, area.height - 4, "open files scroll view fills the tab height \(scrollFrame) area \(area)")
        assertInside(scrollFrame.insetBy(dx: 1, dy: 1), of: "open files", area: area.insetBy(dx: -1, dy: -1))
        XCTAssertEqual(pages.filesText.string, text)
        pages.filesText.layoutManager?.ensureLayout(for: pages.filesText.textContainer!)
        let used = pages.filesText.layoutManager?.usedRect(for: pages.filesText.textContainer!) ?? .zero
        XCTAssertGreaterThan(used.width, 10)
        XCTAssertGreaterThan(used.height, 10)
        XCTAssertGreaterThan(pages.filesText.visibleRect.width, used.width)
        XCTAssertGreaterThan(pages.filesText.visibleRect.height, used.height)
    }

    private func select(_ index: Int, _ pages: ProcessInspectorTabs, in window: NSWindow) {
        pages.tabView.selectTabViewItem(at: index)
        layout(window)
    }

    private func layout(_ window: NSWindow) {
        window.layoutIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func contentArea(_ box: NSBox, in window: NSWindow) -> NSRect {
        let content = window.contentView!
        let interior = box.bounds.insetBy(dx: box.contentViewMargins.width, dy: box.contentViewMargins.height)
        return box.convert(interior, to: content)
    }

    private func frame(of title: String, in pages: ProcessInspectorTabs, window: NSWindow) -> NSRect {
        frame(textField(title, in: pages.box), in: window)
    }

    private func valueFrame(beside title: String, in pages: ProcessInspectorTabs, window: NSWindow) -> NSRect {
        let label = textField(title, in: pages.box)
        let labelFrame = frame(label, in: window)
        let values = textFields(in: pages.box).filter { field in
            field !== label && abs(frame(field, in: window).midY - labelFrame.midY) < 1
        }
        let match = values.first { frame($0, in: window).minX >= labelFrame.maxX - 1 }
        return frame(match!, in: window)
    }

    private func frame(_ view: NSView, in window: NSWindow) -> NSRect {
        view.convert(view.bounds, to: window.contentView)
    }

    private func textField(_ title: String, in root: NSView) -> NSTextField {
        textFields(in: root).first { $0.stringValue == title }!
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        var found: [NSTextField] = []
        if let field = view as? NSTextField {
            found.append(field)
        }
        for subview in view.subviews {
            found.append(contentsOf: textFields(in: subview))
        }
        return found
    }

    private func assertInside(_ row: NSRect, of title: String, area: NSRect) {
        XCTAssertTrue(
            area.insetBy(dx: -0.5, dy: -0.5).contains(row),
            "\(title) \(row) is outside the tab box \(area)"
        )
    }
}
