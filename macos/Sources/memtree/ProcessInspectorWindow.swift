import AppKit
import Darwin
import MemtreeCore

/// Activity Monitor style info window for one process. It exists only while it
/// is open: closing it stops the timer and drops the controller.
@MainActor
final class ProcessInspectorController: NSWindowController, NSWindowDelegate {
    private static var open: [Int32: ProcessInspectorController] = [:]
    private static var cascadePoint: NSPoint?

    static func show(pid: Int32) {
        guard pid > 0 else { return }
        if let existing = open[pid] {
            WindowFront.bring(existing.window)
            return
        }
        let controller = ProcessInspectorController(pid: pid)
        open[pid] = controller
        controller.start()
    }

    private enum Field: Hashable {
        case path, arguments, user, group, cpu, hangs
        case workingDirectory, launchd, tty, ports
    }

    private let pid: Int32
    private var current: ProcessInspection
    private var fields: [Field: NSTextField] = [:]
    private var copyButtons: [Field: NSButton] = [:]
    private let parentButton = NSButton(title: "", target: nil, action: nil)
    private let parentChain = NSStackView()
    private let responsibleButton = NSButton(title: "", target: nil, action: nil)
    private let tabs = NSSegmentedControl(
        labels: ["Memory", "Statistics", "Open Files and Ports"],
        trackingMode: .selectOne, target: nil, action: nil
    )
    private let pages = ProcessInspectorTabs()
    private let sampleButton = NSButton(title: "Sample", target: nil, action: nil)
    private let quitButton = NSButton(title: "Quit", target: nil, action: nil)
    private var timer: DispatchSourceTimer?
    private var loading = false
    private var closed = false
    private var sampling = false
    private var lastCPU: (nanos: UInt64, at: TimeInterval)?

    init(pid: Int32) {
        self.pid = pid
        self.current = ProcessInspection(pid: pid)
        let window = DismissKeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 500, height: 520)
        window.title = "PID \(pid)"
        super.init(window: window)
        window.delegate = self
        build(in: window)
        place(window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func start() {
        WindowFront.bring(window)
        refresh()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(2), leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        self.timer = timer
    }

    private func place(_ window: NSWindow) {
        if let point = Self.cascadePoint, NSScreen.screens.contains(where: { $0.visibleFrame.contains(point) }) {
            Self.cascadePoint = window.cascadeTopLeft(from: point)
        } else {
            window.center()
            Self.cascadePoint = window.cascadeTopLeft(from: NSPoint(x: window.frame.minX, y: window.frame.maxY))
        }
    }

    // MARK: Layout

    private func build(in window: NSWindow) {
        guard let content = window.contentView else { return }
        parentButton.isBordered = false
        parentButton.focusRingType = .none
        parentButton.refusesFirstResponder = true
        parentButton.target = self
        parentButton.action = #selector(openParent)
        parentButton.alignment = .left
        parentButton.setContentHuggingPriority(.required, for: .horizontal)
        styleLink(responsibleButton, action: #selector(openResponsible))
        parentChain.orientation = .horizontal
        parentChain.alignment = .centerY
        parentChain.spacing = 4
        parentChain.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let header = NSGridView(numberOfColumns: 4, rows: 0)
        header.rowSpacing = 6
        header.columnSpacing = 8
        header.addRow(with: [caption("Executable Path:"), valueRow(.path, action: #selector(copyExecutablePath)), NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 0, length: 1))
        header.addRow(with: [caption("Arguments:"), valueRow(.arguments, action: #selector(copyArgumentsText)), NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 1, length: 1))
        header.addRow(with: [caption("Parent Process:"), parentButton, caption("User:"), field(.user)])
        header.addRow(with: [caption("Process Group:"), field(.group), caption("Recent Hangs:"), field(.hangs)])
        header.addRow(with: [caption("% CPU:"), field(.cpu), NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.addRow(with: [NSGridCell.emptyContentView, originHeading(), NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 5, length: 1))
        header.addRow(with: [caption("Working Directory:"), valueRow(.workingDirectory, action: #selector(copyWorkingDirectory)), NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 6, length: 1))
        header.addRow(with: [caption("Parents:"), parentChain, NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 7, length: 1))
        header.addRow(with: [caption("Responsible App:"), responsibleButton, NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 8, length: 1))
        header.addRow(with: [caption("Launchd:"), field(.launchd), caption("TTY:"), field(.tty)])
        header.addRow(with: [caption("Listening Ports:"), field(.ports), NSGridCell.emptyContentView, NSGridCell.emptyContentView])
        header.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: 10, length: 1))
        header.column(at: 0).xPlacement = .trailing
        header.column(at: 2).xPlacement = .trailing
        header.column(at: 2).leadingPadding = 16
        fields[.path]?.lineBreakMode = .byTruncatingMiddle
        fields[.path]?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fields[.arguments]?.lineBreakMode = .byTruncatingMiddle
        fields[.arguments]?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fields[.workingDirectory]?.lineBreakMode = .byTruncatingMiddle
        fields[.workingDirectory]?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fields[.ports]?.lineBreakMode = .byTruncatingTail
        fields[.ports]?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(tabChanged)

        let box = pages.box
        box.setContentHuggingPriority(.defaultLow, for: .vertical)

        sampleButton.target = self
        sampleButton.action = #selector(sampleProcess)
        sampleButton.bezelStyle = .rounded
        quitButton.target = self
        quitButton.action = #selector(quitProcess)
        quitButton.bezelStyle = .rounded
        let buttons = NSStackView(views: [sampleButton, quitButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [header, tabs, box, buttons])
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
            header.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor, constant: -20),
            tabs.centerXAnchor.constraint(equalTo: stack.centerXAnchor),
            box.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20),
            box.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
            box.heightAnchor.constraint(greaterThanOrEqualToConstant: 200)
        ])
    }

    private func originHeading() -> NSTextField {
        let label = NSTextField(labelWithString: "Origin")
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.alignment = .left
        return label
    }

    private func styleLink(_ button: NSButton, action: Selector) {
        button.isBordered = false
        button.focusRingType = .none
        button.refusesFirstResponder = true
        button.target = self
        button.action = action
        button.alignment = .left
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    private func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        return label
    }

    /// The full value sits in a selectable field. The button copies that whole value,
    /// and a drag selection still copies with ⌘C.
    private func valueRow(_ key: Field, action: Selector) -> NSStackView {
        let label = field(key)
        let button = copyButton(action)
        copyButtons[key] = button
        let stack = NSStackView(views: [label, button])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return stack
    }

    private func copyButton(_ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
            ?? NSImage(size: NSSize(width: 12, height: 12))
        let button = NSButton(image: image, target: self, action: action)
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        button.controlSize = .small
        button.toolTip = "Copy"
        button.refusesFirstResponder = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    private func field(_ key: Field) -> NSTextField {
        let label = NSTextField(labelWithString: ProcessInspectorFormat.unavailable)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingTail
        fields[key] = label
        return label
    }

    private func set(_ key: Field, _ text: String) {
        guard let label = fields[key], label.stringValue != text else { return }
        label.stringValue = text
    }

    // MARK: Data

    private func refresh() {
        guard !loading, !closed else { return }
        loading = true
        let pid = self.pid
        let regions = tabs.selectedSegment == 0
        let assertions = tabs.selectedSegment == 1
        Task { [weak self] in
            let inspection = await Task.detached(priority: .utility) {
                var result = ProcessInspector.inspect(pid: pid, includeRegions: regions)
                if result.exists {
                    result.origin = ProcessOriginReader.read(pid: pid, files: ProcessInspector.openFiles(pid: pid))
                }
                if assertions, result.exists {
                    result.assertions = PowerAssertions.count(pid: pid)
                }
                return result
            }.value
            self?.apply(inspection)
        }
    }

    private func apply(_ inspection: ProcessInspection) {
        loading = false
        guard !closed else { return }
        guard inspection.exists else {
            markExited()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        var cpu: Double?
        if let nanos = inspection.cpuNanos {
            if let last = lastCPU {
                cpu = ProcessInspectorFormat.cpuPercent(previousNanos: last.nanos, currentNanos: nanos, elapsedSeconds: now - last.at)
            }
            lastCPU = (nanos, now)
        }
        let keepRegions = tabs.selectedSegment != 0
        var next = inspection
        if keepRegions {
            next.sharedSize = current.sharedSize
            next.privateSize = current.privateSize
        }
        if tabs.selectedSegment != 1 {
            next.assertions = current.assertions
        }
        current = next

        window?.title = "\(next.name) (\(pid))"
        window?.subtitle = next.subtitle ?? ""
        let path = next.path.isEmpty ? ProcessInspectorFormat.unavailable : next.path
        set(.path, path)
        fields[.path]?.toolTip = next.path
        copyButtons[.path]?.isEnabled = !next.path.isEmpty
        let arguments = ProcessArguments.display(next.arguments)
        set(.arguments, arguments)
        fields[.arguments]?.toolTip = arguments
        copyButtons[.arguments]?.isEnabled = arguments != "Unknown" && arguments != ProcessInspectorFormat.unavailable
        if next.ppid > 0 {
            let name = next.parentName.isEmpty ? "PID" : next.parentName
            parentButton.attributedTitle = NSAttributedString(string: "\(name) (\(next.ppid))", attributes: [
                .foregroundColor: NSColor.linkColor,
                .font: NSFont.systemFont(ofSize: 12)
            ])
            parentButton.isEnabled = true
        } else {
            parentButton.attributedTitle = NSAttributedString(string: ProcessInspectorFormat.unavailable)
            parentButton.isEnabled = false
        }
        if let uid = next.uid {
            set(.user, "\(AccountName.display(uid: uid)) (\(uid))")
        }
        set(.group, next.pgid > 0 ? "\(next.groupName.isEmpty ? "PID" : next.groupName) (\(next.pgid))" : ProcessInspectorFormat.unavailable)
        if let cpu { set(.cpu, ProcessInspectorFormat.percent(cpu)) }
        if let origin = next.origin {
            showOrigin(origin)
        }

        pages.set(.footprint, ProcessInspectorFormat.bytes(next.footprint))
        pages.set(.real, ProcessInspectorFormat.bytes(next.residentSize))
        pages.set(.virtual, ProcessInspectorFormat.bytes(next.virtualSize))
        pages.set(.shared, ProcessInspectorFormat.bytes(next.sharedSize))
        pages.set(.privateMemory, ProcessInspectorFormat.bytes(next.privateSize))

        pages.set(.threads, ProcessInspectorFormat.count(next.threads))
        pages.set(.cpuTime, ProcessInspectorFormat.cpuTime(nanos: next.cpuNanos))
        pages.set(.contextSwitches, ProcessInspectorFormat.count(next.contextSwitches))
        pages.set(.faults, ProcessInspectorFormat.count(next.faults))
        pages.set(.assertions, ProcessInspectorFormat.count(next.assertions))
        pages.set(.pageIns, ProcessInspectorFormat.count(next.pageIns))
        pages.set(.messagesIn, ProcessInspectorFormat.count(next.machMessagesIn))
        pages.set(.messagesOut, ProcessInspectorFormat.count(next.machMessagesOut))
        pages.set(.machCalls, ProcessInspectorFormat.count(next.machSyscalls))
        pages.set(.unixCalls, ProcessInspectorFormat.count(next.unixSyscalls))
    }

    private func showOrigin(_ origin: ProcessOrigin) {
        set(.workingDirectory, origin.workingDirectory.display)
        fields[.workingDirectory]?.toolTip = origin.workingDirectory.copyText
        copyButtons[.workingDirectory]?.isEnabled = origin.workingDirectory.copyText != nil
        set(.launchd, origin.launchd.display)
        set(.tty, origin.tty.display)
        set(.ports, origin.listeningPorts.display)
        fields[.ports]?.toolTip = origin.listeningPorts.copyText
        showParentChain(origin)
        if let pid = origin.responsiblePID, case .value(let name) = origin.responsibleName {
            responsibleButton.tag = Int(pid)
            responsibleButton.attributedTitle = linkTitle("\(name) (\(pid))")
            responsibleButton.isEnabled = true
        } else {
            responsibleButton.tag = 0
            responsibleButton.attributedTitle = NSAttributedString(string: origin.responsibleName.display)
            responsibleButton.isEnabled = false
        }
    }

    private func showParentChain(_ origin: ProcessOrigin) {
        parentChain.arrangedSubviews.forEach { view in
            parentChain.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if origin.parents.isEmpty {
            let text = origin.parentsUnreadable ? OriginText.unavailable.display : OriginText.none.display
            parentChain.addArrangedSubview(plain(text))
            return
        }
        for (index, ancestor) in origin.parents.enumerated() {
            if index > 0 { parentChain.addArrangedSubview(plain("›")) }
            let button = NSButton(title: "", target: self, action: #selector(openAncestor(_:)))
            button.tag = Int(ancestor.pid)
            button.isBordered = false
            button.focusRingType = .none
            button.refusesFirstResponder = true
            button.attributedTitle = linkTitle("\(ancestor.name) (\(ancestor.pid))")
            button.setContentHuggingPriority(.required, for: .horizontal)
            parentChain.addArrangedSubview(button)
        }
        if origin.parentsUnreadable {
            parentChain.addArrangedSubview(plain("›"))
            parentChain.addArrangedSubview(plain(OriginText.unavailable.display))
        }
    }

    private func linkTitle(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .foregroundColor: NSColor.linkColor,
            .font: NSFont.systemFont(ofSize: 12)
        ])
    }

    private func plain(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    private func markExited() {
        timer?.cancel()
        timer = nil
        let name = current.name.isEmpty ? "PID" : current.name
        window?.title = "\(name) (\(pid)) — Exited"
        set(.cpu, ProcessInspectorFormat.unavailable)
        quitButton.isEnabled = false
        sampleButton.isEnabled = false
    }

    private func loadFiles() {
        let pid = self.pid
        pages.filesText.string = "Reading…"
        Task { [weak self] in
            let entries = await Task.detached(priority: .utility) {
                ProcessInspector.openFiles(pid: pid)
            }.value
            guard let self, !self.closed else { return }
            if let entries {
                self.pages.filesText.string = entries.map(OpenFileFormat.line).joined(separator: "\n")
            } else {
                self.pages.filesText.string = "Open files are not available for this process."
            }
        }
    }

    // MARK: Actions

    @objc private func tabChanged() {
        let index = max(0, tabs.selectedSegment)
        pages.tabView.selectTabViewItem(at: index)
        if index == 2 {
            loadFiles()
        } else {
            refresh()
        }
    }

    @objc private func copyExecutablePath() {
        copyWholeValue(current.path)
    }

    @objc private func copyArgumentsText() {
        let text = ProcessArguments.display(current.arguments)
        guard text != "Unknown", text != ProcessInspectorFormat.unavailable else { return }
        copyWholeValue(text)
    }

    private func copyWholeValue(_ text: String) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @objc private func copyWorkingDirectory() {
        guard let text = current.origin?.workingDirectory.copyText else { return }
        copyWholeValue(text)
    }

    @objc private func openParent() {
        guard current.ppid > 0 else { return }
        ProcessInspectorController.show(pid: current.ppid)
    }

    @objc private func openResponsible() {
        let pid = Int32(responsibleButton.tag)
        guard pid > 0 else { return }
        ProcessInspectorController.show(pid: pid)
    }

    @objc private func openAncestor(_ sender: NSButton) {
        let pid = Int32(sender.tag)
        guard pid > 0 else { return }
        ProcessInspectorController.show(pid: pid)
    }

    @objc private func quitProcess() {
        guard let window else { return }
        let name = current.name.isEmpty ? "PID" : current.name
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Are you sure you want to quit this process?"
        alert.informativeText = "\(name) (\(pid))\nForce Quit ends it immediately, and unsaved work may be lost."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Force Quit")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            let signal: Int32
            switch response {
            case .alertFirstButtonReturn: signal = SIGTERM
            case .alertSecondButtonReturn: signal = SIGKILL
            default: return
            }
            switch ProcessSignal.send(pid: self.pid, signal: signal) {
            case .sent:
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                    self?.refresh()
                }
            case .rejected:
                self.showFailure("This process cannot be quit.")
            case .failed(let message):
                self.showFailure(message)
            }
        }
    }

    private func showFailure(_ message: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Could not quit"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window) { _ in }
    }

    @objc private func sampleProcess() {
        guard !sampling else { return }
        sampling = true
        sampleButton.isEnabled = false
        sampleButton.title = "Sampling…"
        let pid = self.pid
        let name = current.name.isEmpty ? "PID" : current.name
        let directory = FileManager.default.temporaryDirectory
        let token = UUID().uuidString
        let reportURL = directory.appendingPathComponent("memtree-sample-\(pid)-\(token).txt")
        let logURL = directory.appendingPathComponent("memtree-sample-\(pid)-\(token).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let log = FileHandle(forWritingAtPath: logURL.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(pid), "3", "-file", reportURL.path]
        process.standardOutput = log ?? FileHandle.nullDevice
        process.standardError = log ?? FileHandle.nullDevice
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            let report = try? String(contentsOf: reportURL, encoding: .utf8)
            let output = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            try? FileManager.default.removeItem(at: reportURL)
            try? FileManager.default.removeItem(at: logURL)
            Task { @MainActor in
                ProcessInspectorController.finishSample(pid: pid, name: name, report: report, output: output, status: status)
            }
        }
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: logURL)
            finishSampling()
            TextReportWindowController.show(title: "Sample of \(name) (\(pid))", text: "Could not start /usr/bin/sample.")
        }
        try? log?.close()
    }

    private static func finishSample(pid: Int32, name: String, report: String?, output: String, status: Int32) {
        open[pid]?.finishSampling()
        let text: String
        if let report, !report.isEmpty {
            text = report
        } else if !output.isEmpty {
            text = output
        } else {
            text = "sample exited with status \(status)."
        }
        TextReportWindowController.show(title: "Sample of \(name) (\(pid))", text: text)
    }

    private func finishSampling() {
        sampling = false
        sampleButton.title = "Sample"
        sampleButton.isEnabled = !closed && timer != nil
    }

    func windowWillClose(_ notification: Notification) {
        closed = true
        timer?.cancel()
        timer = nil
        pages.filesText.string = ""
        let pid = self.pid
        Task { @MainActor in
            if ProcessInspectorController.open[pid] === self {
                ProcessInspectorController.open[pid] = nil
            }
            malloc_zone_pressure_relief(malloc_default_zone(), 0)
        }
    }
}

/// Plain monospaced text in its own window, used for sample reports.
@MainActor
final class TextReportWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [TextReportWindowController] = []

    static func show(title: String, text: String) {
        let window = DismissKeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.title = title
        let scroll = NSTextView.scrollableTextView()
        scroll.hasHorizontalScroller = true
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isSelectable = true
            view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            view.isHorizontallyResizable = true
            view.textContainer?.widthTracksTextView = false
            view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            view.string = text
        }
        window.contentView = scroll
        let controller = TextReportWindowController(window: window)
        window.delegate = controller
        open.append(controller)
        window.center()
        WindowFront.bring(window)
    }

    func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            TextReportWindowController.open.removeAll { $0 === self }
            malloc_zone_pressure_relief(malloc_default_zone(), 0)
        }
    }
}
