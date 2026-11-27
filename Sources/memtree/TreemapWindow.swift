import AppKit
import Darwin
import MemtreeCore

@MainActor
final class TreemapWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    private let canvas = TreemapCanvasView()
    private let backButton = NSButton(title: "뒤로", target: nil, action: nil)
    private let crumbStack = NSStackView()
    private let modeControl = NSSegmentedControl(labels: ["메모리", "CPU"], trackingMode: .selectOne, target: nil, action: nil)
    private let footer = NSTextField(labelWithString: "수집 중")
    private var groups: [ProcessGroup] = []
    private var baseline: ProcessCPUBaseline?
    private var mode: TreemapMode = .memory
    private var offset = 0
    private var loading = false
    private var closed = false
    private var refreshTimer: DispatchSourceTimer?
    private let capturedAt = DateFormatter()

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.title = "memtree"
        window.isReleasedWhenClosed = true
        window.minSize = NSSize(width: 520, height: 360)
        window.setContentSize(NSSize(width: 800, height: 560))
        window.center()
        self.init(window: window)
        window.delegate = self
        capturedAt.dateFormat = "HH:mm:ss"
        buildContent()
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        reload(waitIfNeeded: baseline == nil)
        scheduleRefresh()
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        canvas.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        footer.lineBreakMode = .byTruncatingTail
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.bezelStyle = .rounded
        backButton.controlSize = .small
        backButton.font = NSFont.systemFont(ofSize: 12)
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.selectedSegment = 0
        modeControl.controlSize = .small
        crumbStack.orientation = .horizontal
        crumbStack.spacing = 4
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        backButton.translatesAutoresizingMaskIntoConstraints = false
        crumbStack.translatesAutoresizingMaskIntoConstraints = false
        modeControl.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(backButton)
        header.addSubview(crumbStack)
        header.addSubview(modeControl)
        content.addSubview(header)
        content.addSubview(canvas)
        content.addSubview(footer)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 40),
            backButton.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            backButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            crumbStack.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            crumbStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            crumbStack.trailingAnchor.constraint(lessThanOrEqualTo: modeControl.leadingAnchor, constant: -8),
            modeControl.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -12),
            modeControl.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            canvas.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            canvas.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -4)
        ])
        canvas.onSelectOther = { [weak self] in self?.drill() }
        canvas.onHover = { [weak self] tile in self?.showHover(tile) }
    }

    private func scheduleRefresh() {
        refreshTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(4), repeating: .seconds(4), leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            self?.reload(waitIfNeeded: false)
        }
        timer.resume()
        refreshTimer = timer
    }

    private func reload(waitIfNeeded: Bool) {
        guard !loading else { return }
        loading = true
        let previous = baseline
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                autoreleasepool {
                    ProcessSnapshotter.capture(previous: previous, waitIfNeeded: waitIfNeeded)
                }
            }.value
            self?.apply(snapshot)
        }
    }

    private func apply(_ snapshot: ProcessSnapshot) {
        loading = false
        guard !closed, window?.isVisible == true else { return }
        groups = snapshot.groups
        baseline = snapshot.baseline
        redraw()
    }

    private func redraw() {
        let items = TreemapPaging.items(groups: groups, mode: mode)
        let page = TreemapPaging.page(items: items, offset: offset)
        if page.isEmpty, offset > 0 {
            offset = max(0, offset - TreemapPaging.pageSize)
            redraw()
            return
        }
        let total = items.reduce(0) { $0 + $1.value }
        canvas.update(page: page, mode: mode, total: total)
        backButton.isEnabled = offset > 0
        rebuildCrumbs()
        let value: String
        switch mode {
        case .memory:
            value = ByteFormat.string(groups.reduce(0) { $0 + $1.footprint })
        case .cpu:
            let cpu = groups.reduce(0) { $0 + ($1.cpuPercent ?? 0) }
            value = String(format: "%.1f%%", cpu)
        }
        let unreadable = groups.reduce(0) { $0 + $1.unreadableCount }
        var line = "합계 \(value) · \(capturedAt.string(from: Date()))"
        if unreadable > 0 { line += " · 권한 없음 \(unreadable)개" }
        footer.stringValue = line
        defaultFooter = line
    }

    private var defaultFooter = ""

    private func showHover(_ tile: DrawTile?) {
        guard let tile else {
            footer.stringValue = defaultFooter
            return
        }
        let items = TreemapPaging.items(groups: groups, mode: mode)
        let total = items.reduce(0) { $0 + $1.value }
        let share = total > 0 ? tileValue(tile) / total * 100 : 0
        var line = "\(tile.name)  \(tile.valueText) · 전체의 \(Int(share.rounded()))%"
        if let match = pageMatch(tile) {
            line += " · 프로세스 \(match.childCount)"
            if let pid = match.pid { line += " · PID \(pid)" }
        }
        footer.stringValue = line
    }

    private func tileValue(_ tile: DrawTile) -> Double {
        pageMatch(tile)?.value ?? 0
    }

    private func pageMatch(_ tile: DrawTile) -> TreemapItem? {
        let items = TreemapPaging.items(groups: groups, mode: mode)
        return TreemapPaging.page(items: items, offset: offset).first { $0.id == tile.id }
    }

    private func rebuildCrumbs() {
        crumbStack.arrangedSubviews.forEach { view in
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for crumb in TreemapPaging.breadcrumbs(offset: offset) {
            let button = NSButton(title: crumb.title, target: self, action: #selector(crumbTapped(_:)))
            button.tag = crumb.offset
            button.isBordered = false
            button.font = NSFont.systemFont(ofSize: 12, weight: crumb.offset == offset ? .semibold : .regular)
            crumbStack.addArrangedSubview(button)
            if crumb.offset != offset {
                let separator = NSTextField(labelWithString: "/")
                separator.font = NSFont.systemFont(ofSize: 12)
                crumbStack.addArrangedSubview(separator)
            }
        }
    }

    @objc private func goBack() {
        offset = max(0, offset - TreemapPaging.pageSize)
        redraw()
    }

    @objc private func crumbTapped(_ sender: NSButton) {
        offset = sender.tag
        redraw()
    }

    @objc private func modeChanged() {
        mode = modeControl.selectedSegment == 1 ? .cpu : .memory
        offset = 0
        if mode == .cpu, baseline == nil {
            reload(waitIfNeeded: true)
        }
        redraw()
    }

    private func drill() {
        offset += TreemapPaging.pageSize
        redraw()
    }

    func windowWillClose(_ notification: Notification) {
        closed = true
        refreshTimer?.cancel()
        refreshTimer = nil
        groups = []
        baseline = nil
        canvas.update(page: [], mode: .memory, total: 0)
        onClose?()
        onClose = nil
        malloc_zone_pressure_relief(malloc_default_zone(), 0)
    }
}

final class TreemapCanvasView: NSView {
    var onSelectOther: (() -> Void)?
    var onHover: ((DrawTile?) -> Void)?
    private var page: [TreemapItem] = []
    private var tiles: [DrawTile] = []
    private var mode: TreemapMode = .memory

    override var isFlipped: Bool { false }

    func update(page: [TreemapItem], mode: TreemapMode, total: Double) {
        self.page = page
        self.mode = mode
        _ = total
        relayout()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        relayout()
        needsDisplay = true
    }

    private func relayout() {
        guard bounds.width > 1, bounds.height > 1 else {
            tiles = []
            return
        }
        tiles = TreemapRenderer.tiles(
            page: page,
            mode: mode,
            in: TreemapRect(x: 0, y: 0, width: Double(bounds.width), height: Double(bounds.height))
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if tiles.isEmpty { relayout() }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        TreemapRenderer.draw(tiles, in: context, canvas: bounds.size, dark: dark)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onHover?(tiles.first { tile in
            CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height).contains(point)
        })
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let tile = tiles.first(where: { tile in
            CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height).contains(point)
        }), tile.isOther else { return }
        onSelectOther?()
    }
}
