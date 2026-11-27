import AppKit

/// Memory, Statistics, and Open Files pages inside the process info window.
/// The box is the view the window embeds under the segmented control.
@MainActor
public final class ProcessInspectorTabs {
    public enum Field: Hashable {
        case footprint, real, virtual, shared, privateMemory
        case threads, ports, cpuTime, contextSwitches, faults, assertions
        case pageIns, messagesIn, messagesOut, machCalls, unixCalls
    }

    public let box: NSBox
    public let tabView = NSTabView()
    public let filesText: NSTextView
    private var values: [Field: NSTextField] = [:]

    public init() {
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else {
            fatalError("NSTextView.scrollableTextView() has no text view")
        }
        filesText = text
        let box = NSBox()
        box.boxType = .primary
        box.titlePosition = .noTitle
        box.contentViewMargins = NSSize(width: 8, height: 8)
        self.box = box

        tabView.tabViewType = .noTabsNoBorder
        tabView.addTabViewItem(item(memoryView()))
        tabView.addTabViewItem(item(statisticsView()))
        tabView.addTabViewItem(item(filesView(scroll)))
        // NSBox pins contentView with autoresizing-mask constraints. Turning
        // translatesAutoresizingMaskIntoConstraints off skips them, and the tab
        // view stays at its fitting size (width 0) on the unflipped bottom-left.
        box.contentView = tabView
    }

    public func set(_ key: Field, _ text: String) {
        guard let label = values[key], label.stringValue != text else { return }
        label.stringValue = text
    }

    private func item(_ view: NSView) -> NSTabViewItem {
        let item = NSTabViewItem()
        item.view = view
        return item
    }

    private func memoryView() -> NSView {
        wrap(grid([
            ("Memory:", .footprint),
            ("Real Memory Size:", .real),
            ("Virtual Memory Size:", .virtual),
            ("Shared Memory Size:", .shared),
            ("Private Memory Size:", .privateMemory)
        ]))
    }

    private func statisticsView() -> NSView {
        let left = grid([
            ("Threads:", .threads),
            ("Ports:", .ports),
            ("CPU Time:", .cpuTime),
            ("Context Switches:", .contextSwitches),
            ("Faults:", .faults),
            ("Assertions:", .assertions)
        ])
        let right = grid([
            ("Page Ins:", .pageIns),
            ("Mach Messages In:", .messagesIn),
            ("Mach Messages Out:", .messagesOut),
            ("Mach System Calls:", .machCalls),
            ("Unix System Calls:", .unixCalls)
        ])
        let pair = NSStackView(views: [left, right])
        pair.orientation = .horizontal
        pair.alignment = .top
        pair.spacing = 32
        return wrap(pair)
    }

    private func filesView(_ scroll: NSScrollView) -> NSView {
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasHorizontalScroller = true
        filesText.isEditable = false
        filesText.isSelectable = true
        filesText.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        filesText.isHorizontallyResizable = true
        filesText.textContainer?.widthTracksTextView = false
        filesText.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let container = NSView()
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    private func grid(_ rows: [(String, Field)]) -> NSView {
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 6
        grid.columnSpacing = 8
        for (title, key) in rows {
            grid.addRow(with: [caption(title), field(key)])
        }
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        return grid
    }

    private func wrap(_ view: NSView) -> NSView {
        let container = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            view.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -12),
            view.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -12)
        ])
        return container
    }

    private func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        return label
    }

    private func field(_ key: Field) -> NSTextField {
        let label = NSTextField(labelWithString: ProcessInspectorFormat.unavailable)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.alignment = .left
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingTail
        values[key] = label
        return label
    }
}
