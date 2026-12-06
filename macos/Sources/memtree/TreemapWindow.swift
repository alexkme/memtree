import AppKit
import Darwin
import MemtreeCore
import QuartzCore

@MainActor
final class TreemapWindowController: NSWindowController, NSWindowDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    var onClose: (() -> Void)?

    private let canvas = TreemapCanvasView()
    private let backButton = NSButton()
    private let crumbStack = NSStackView()
    private let modeControl = NSSegmentedControl(labels: ["Memory", "CPU"], trackingMode: .selectOne, target: nil, action: nil)
    private let searchButton = TitlebarIconButton()
    private let settingsButton = TitlebarIconButton()
    private let burstButton = NSButton()
    private let pauseButton = NSButton()
    private let pauseStamp = NSTextField(labelWithString: "")
    private var burstEnabled = false
    private var paused = false
    private var pauseStampText = ""
    private var trailingCluster: NSView?
    private var trailingAccessory: NSTitlebarAccessoryViewController?
    private var trailingWidth: NSLayoutConstraint?
    private var stampWidth: NSLayoutConstraint?
    private var pauseLeading: NSLayoutConstraint?
    var onShowSettings: (() -> Void)?
    var onWatches: (([GroupWatch]) -> Void)?
    private let searchPanel = NSView()
    private let searchBox = SearchChrome()
    private let searchField = NSSearchField()
    private let searchScroll = NSScrollView()
    private let searchTable = NSTableView()
    private let searchEmpty = NSTextField(labelWithString: "No matches")
    private let searchSource = SearchResultSource()
    private var searchHits: [TreemapSearchHit] = []
    private var searchHeight: NSLayoutConstraint?
    private let hoverTip = HoverTip()
    private let detailSource = DetailOutlineSource()
    private let detailScroll = NSScrollView()
    private let detailTable = NSOutlineView()
    private let detailSearch = NSSearchField()
    private var detailSearchRowHeight: NSLayoutConstraint?
    private var detailQuery = ""
    private let quitButton = NSButton(title: "Quit", target: nil, action: nil)
    private let forceButton = NSButton(title: "Force Quit", target: nil, action: nil)
    private let detailMenu = NSMenu()
    private var detailMenuOpen = false
    private let columnStore = ProcessListColumnStore(defaults: .standard)
    private var applyingColumnLayout = false
    private var selectedMember: GroupMember?
    private var detailSort = MemberSort.matching(.memory)
    private var detailSortPinned = false
    private var detailWindow: NSWindow?
    private let detailEmpty = NSTextField(labelWithString: "No processes left")
    private var vacancySchedule = ProcessListCloseSchedule.idle
    private var vacancyTimer: DispatchSourceTimer?
    private var hoverScreenPoint: NSPoint?
    private var detailGroupID: String?
    private var pinnedPID: Int32?
    private var afterLoad: (() -> Void)?
    private static let allProcessesGroupID = "memtree.all-processes"
    private var groups: [ProcessGroup] = []
    private var hasProcessSnapshot = false
    private var baseline: ProcessCPUBaseline?
    private var mode: TreemapMode = .memory
    private var nav = TreemapNavState()
    private var pageSize: Int { nav.pageSize }
    private var offset: Int { nav.offset }
    private var fixedPageSize = TreemapPaging.pageSize
    private var dynamicPageCount = false
    private var pageCoefficient = TreemapCount.coefficient
    private var syncingPage = false
    var onCanvasArea: ((Double) -> Void)?
    private var areaExponent = TreemapScale.exponent
    private var animateTreemap = true
    private var watches: [GroupWatch] = []
    private var paint = TreemapPaint.classic
    private var loading = false
    private var animateNextRefresh = true
    private var closed = false
    private var refreshTimer: DispatchSourceTimer?
    private var navigationAccessory: NSTitlebarAccessoryViewController?

    convenience init() {
        let window = BackMouseWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.title = "Collecting"
        window.titleVisibility = .visible
        window.acceptsMouseMovedEvents = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .automatic
        window.isReleasedWhenClosed = true
        window.minSize = NSSize(width: 520, height: 360)
        window.setContentSize(NSSize(width: 960, height: 560))
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.center()
        self.init(window: window)
        window.delegate = self
        window.onBackMouse = { [weak self] in self?.stepBack() }
        window.onForwardMouse = { [weak self] in self?.stepForward() ?? false }
        window.onFind = { [weak self] in self?.openSearch() }
        window.onSettings = { [weak self] in self?.showSettings() }
        window.onCancel = { [weak self] in self?.handleEscape() ?? false }
        TreemapShortcutMenu.install()
        buildContent()
    }

    func show(moveToActiveSpace: Bool = false) {
        WindowFront.bring(window, moveToActiveSpace: moveToActiveSpace)
        reload(waitIfNeeded: baseline == nil)
        scheduleRefresh()
    }

    /// Brings the treemap forward in a chosen mode. A menu bar click still toggles; this does not.
    func present(mode next: TreemapMode) {
        let changed = mode != next
        if changed {
            mode = next
            modeControl.selectedSegment = next == .cpu ? 1 : 0
            nav.reset()
        }
        let fullscreen = window?.styleMask.contains(.fullScreen) == true
        show(moveToActiveSpace: !fullscreen)
        if changed, baseline != nil {
            redraw()
        }
    }

    /// Opens the full process list. A known PID is expanded through its ancestors and selected.
    /// An unknown PID still opens the full list.
    func openLinkedProcessList(pid: Int32?) {
        let deliver = { [weak self] in
            guard let self else { return }
            let known = Set(self.groups.flatMap { $0.members.map(\.pid) })
            let target = ProcessListLink.target(pid: pid, knownPIDs: known)
            self.detailGroupID = Self.allProcessesGroupID
            self.pinnedPID = target.selectPID
            self.refreshDetail(bringForward: true)
        }
        if !groups.isEmpty {
            deliver()
        } else {
            afterLoad = deliver
            if !loading {
                reload(waitIfNeeded: true)
            }
        }
        scheduleRefresh()
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        canvas.translatesAutoresizingMaskIntoConstraints = false
        backButton.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "Back")
        backButton.imagePosition = .imageOnly
        backButton.bezelStyle = .texturedRounded
        backButton.controlSize = .small
        backButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        backButton.toolTip = "Back"
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.isEnabled = false
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.selectedSegment = 0
        modeControl.controlSize = .small
        modeControl.setContentHuggingPriority(.required, for: .horizontal)
        modeControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        crumbStack.orientation = .horizontal
        crumbStack.spacing = 4
        crumbStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        crumbStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        installDetailWindow()
        content.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        canvas.onSelectOther = { [weak self] in self?.drill() }
        canvas.onSelectGroup = { [weak self] id in
            self?.detailGroupID = id
            self?.refreshDetail(bringForward: true)
        }
        canvas.onHover = { [weak self] tile, point in self?.showHover(tile, at: point) }
        canvas.onCanvasResize = { [weak self] in self?.resizePageIfNeeded() }
        canvas.onRightClick = { [weak self] tile, event in
            self?.showWatchMenu(for: tile, event: event)
        }
        canvas.onPointerDown = { [weak self] point in
            guard let self, !self.searchPanel.isHidden else { return false }
            if let host = self.searchPanel.superview,
               self.searchPanel.frame.contains(host.convert(point, from: nil)) {
                self.window?.makeFirstResponder(self.searchField)
                return true
            }
            self.closeSearch()
            return true
        }
        installTitlebar()
        installSearch()
        rebuildCrumbs()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(occlusionChanged(_:)),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
    }

    private func installTitlebar() {
        guard let window else { return }
        backButton.translatesAutoresizingMaskIntoConstraints = false
        crumbStack.translatesAutoresizingMaskIntoConstraints = false
        modeControl.translatesAutoresizingMaskIntoConstraints = false

        let leading = NSView()
        leading.translatesAutoresizingMaskIntoConstraints = false
        leading.addSubview(backButton)
        leading.addSubview(crumbStack)
        NSLayoutConstraint.activate([
            leading.heightAnchor.constraint(equalToConstant: 28),
            backButton.leadingAnchor.constraint(equalTo: leading.leadingAnchor, constant: 12),
            backButton.centerYAnchor.constraint(equalTo: leading.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 28),
            crumbStack.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            crumbStack.trailingAnchor.constraint(lessThanOrEqualTo: leading.trailingAnchor, constant: -12),
            crumbStack.centerYAnchor.constraint(equalTo: leading.centerYAnchor)
        ])
        let leadingAccessory = NSTitlebarAccessoryViewController()
        leadingAccessory.view = leading
        leadingAccessory.layoutAttribute = .bottom
        leadingAccessory.isHidden = true
        navigationAccessory = leadingAccessory

        pauseStamp.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        pauseStamp.textColor = .secondaryLabelColor
        pauseStamp.alignment = .right
        pauseStamp.isHidden = true
        pauseStamp.translatesAutoresizingMaskIntoConstraints = false
        pauseStamp.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pauseButton.imagePosition = .imageOnly
        pauseButton.setButtonType(.pushOnPushOff)
        pauseButton.isBordered = false
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        pauseButton.translatesAutoresizingMaskIntoConstraints = false
        burstButton.imagePosition = .imageOnly
        burstButton.setButtonType(.pushOnPushOff)
        burstButton.isBordered = false
        burstButton.wantsLayer = true
        burstButton.layer?.cornerRadius = 6
        burstButton.target = self
        burstButton.action = #selector(toggleBurst)
        burstButton.translatesAutoresizingMaskIntoConstraints = false
        updateBurstButton()
        let modeWidth = ceil(max(modeControl.intrinsicContentSize.width, modeControl.fittingSize.width))
        let clusterWidth = modeWidth + 76
        let trailing = NSView(frame: NSRect(x: 0, y: 0, width: clusterWidth, height: 22))
        trailing.translatesAutoresizingMaskIntoConstraints = false
        trailingCluster = trailing
        let trailingGap = NSView()
        trailingGap.translatesAutoresizingMaskIntoConstraints = false
        trailing.addSubview(pauseStamp)
        trailing.addSubview(pauseButton)
        trailing.addSubview(burstButton)
        trailing.addSubview(modeControl)
        trailing.addSubview(trailingGap)
        let width = trailing.widthAnchor.constraint(equalToConstant: clusterWidth)
        trailingWidth = width
        let stamp = pauseStamp.widthAnchor.constraint(equalToConstant: 0)
        stampWidth = stamp
        let pauseLead = pauseButton.leadingAnchor.constraint(equalTo: pauseStamp.trailingAnchor)
        pauseLeading = pauseLead
        NSLayoutConstraint.activate([
            trailing.heightAnchor.constraint(equalToConstant: 22),
            width,
            pauseStamp.leadingAnchor.constraint(equalTo: trailing.leadingAnchor),
            pauseStamp.centerYAnchor.constraint(equalTo: trailing.centerYAnchor),
            stamp,
            pauseLead,
            pauseButton.centerYAnchor.constraint(equalTo: trailing.centerYAnchor),
            pauseButton.widthAnchor.constraint(equalToConstant: 28),
            pauseButton.heightAnchor.constraint(equalToConstant: 22),
            burstButton.leadingAnchor.constraint(equalTo: pauseButton.trailingAnchor, constant: 4),
            burstButton.centerYAnchor.constraint(equalTo: trailing.centerYAnchor),
            burstButton.widthAnchor.constraint(equalToConstant: 28),
            burstButton.heightAnchor.constraint(equalToConstant: 22),
            modeControl.leadingAnchor.constraint(equalTo: burstButton.trailingAnchor, constant: 4),
            modeControl.centerYAnchor.constraint(equalTo: trailing.centerYAnchor),
            trailingGap.leadingAnchor.constraint(equalTo: modeControl.trailingAnchor),
            trailingGap.trailingAnchor.constraint(equalTo: trailing.trailingAnchor),
            trailingGap.widthAnchor.constraint(equalToConstant: 12),
            trailingGap.topAnchor.constraint(equalTo: trailing.topAnchor),
            trailingGap.bottomAnchor.constraint(equalTo: trailing.bottomAnchor)
        ])
        updatePauseButton()
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = trailing
        accessory.layoutAttribute = .right
        trailingAccessory = accessory

        let symbol = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        searchButton.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?
            .withSymbolConfiguration(symbol)
        searchButton.contentTintColor = .secondaryLabelColor
        searchButton.toolTip = "Search (⌘F)"
        searchButton.target = self
        searchButton.action = #selector(toggleSearch)
        searchButton.translatesAutoresizingMaskIntoConstraints = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")?
            .withSymbolConfiguration(symbol)
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.toolTip = "Settings (⌘,)"
        settingsButton.target = self
        settingsButton.action = #selector(showSettings)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        let buttonSide: CGFloat = 22
        let buttonGap: CGFloat = 6
        let buttonPad: CGFloat = 3
        let hostWidth = buttonPad + buttonSide + buttonGap + buttonSide + buttonPad
        let hostHeight: CGFloat = 28
        let searchHost = TitlebarIconHost(frame: NSRect(x: 0, y: 0, width: hostWidth, height: hostHeight))
        searchHost.translatesAutoresizingMaskIntoConstraints = false
        searchHost.addSubview(searchButton)
        searchHost.addSubview(settingsButton)
        let searchCenter = searchButton.centerYAnchor.constraint(equalTo: searchHost.centerYAnchor)
        let settingsCenter = settingsButton.centerYAnchor.constraint(equalTo: searchHost.centerYAnchor)
        searchHost.centerConstraints = [searchCenter, settingsCenter]
        NSLayoutConstraint.activate([
            searchHost.widthAnchor.constraint(equalToConstant: hostWidth),
            searchHost.heightAnchor.constraint(equalToConstant: hostHeight),
            searchButton.leadingAnchor.constraint(equalTo: searchHost.leadingAnchor, constant: buttonPad),
            searchCenter,
            searchButton.widthAnchor.constraint(equalToConstant: buttonSide),
            searchButton.heightAnchor.constraint(equalToConstant: buttonSide),
            settingsButton.leadingAnchor.constraint(equalTo: searchButton.trailingAnchor, constant: buttonGap),
            settingsCenter,
            settingsButton.widthAnchor.constraint(equalToConstant: buttonSide),
            settingsButton.heightAnchor.constraint(equalToConstant: buttonSide)
        ])
        let searchAccessory = NSTitlebarAccessoryViewController()
        searchAccessory.view = searchHost
        searchAccessory.layoutAttribute = .left

        window.addTitlebarAccessoryViewController(searchAccessory)
        window.addTitlebarAccessoryViewController(leadingAccessory)
        if let trailingAccessory {
            window.addTitlebarAccessoryViewController(trailingAccessory)
        }
    }

    private func installSearch() {
        guard let content = window?.contentView else { return }
        searchPanel.translatesAutoresizingMaskIntoConstraints = false
        searchPanel.isHidden = true

        searchBox.wantsLayer = true
        searchBox.layer?.cornerRadius = 12
        searchBox.layer?.masksToBounds = true
        searchBox.translatesAutoresizingMaskIntoConstraints = false

        let searchCell = CenteredSearchCell()
        searchCell.isBordered = false
        searchCell.isBezeled = false
        searchCell.drawsBackground = false
        searchCell.isEditable = true
        searchCell.isSelectable = true
        searchCell.searchButtonCell = nil
        searchField.cell = searchCell
        searchField.placeholderString = "Search processes or apps"
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("hit"))
        column.title = ""
        searchTable.addTableColumn(column)
        searchTable.headerView = nil
        searchTable.rowHeight = 40
        searchTable.intercellSpacing = NSSize(width: 0, height: 0)
        searchTable.style = .fullWidth
        searchTable.backgroundColor = .clear
        searchTable.selectionHighlightStyle = .regular
        searchTable.dataSource = searchSource
        searchTable.delegate = searchSource
        searchTable.target = self
        searchTable.action = #selector(commitSearch)
        searchScroll.documentView = searchTable
        searchScroll.hasVerticalScroller = true
        searchScroll.drawsBackground = false
        searchScroll.translatesAutoresizingMaskIntoConstraints = false
        searchScroll.isHidden = true

        searchEmpty.font = NSFont.systemFont(ofSize: 12)
        searchEmpty.textColor = .secondaryLabelColor
        searchEmpty.translatesAutoresizingMaskIntoConstraints = false
        searchEmpty.isHidden = true

        let searchIcon = NSImageView()
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchBox.interactiveViews = [searchField, searchScroll]
        searchBox.onMouseDown = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.searchField)
        }
        searchPanel.addSubview(searchBox)
        searchBox.addSubview(searchField)
        searchBox.addSubview(searchIcon)
        searchBox.addSubview(searchScroll)
        searchBox.addSubview(searchEmpty)
        content.addSubview(searchPanel)
        let barHeight: CGFloat = 44
        let height = searchPanel.heightAnchor.constraint(equalToConstant: barHeight)
        searchHeight = height
        NSLayoutConstraint.activate([
            searchPanel.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            searchPanel.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            searchPanel.widthAnchor.constraint(equalToConstant: 460),
            height,
            searchBox.topAnchor.constraint(equalTo: searchPanel.topAnchor),
            searchBox.leadingAnchor.constraint(equalTo: searchPanel.leadingAnchor),
            searchBox.trailingAnchor.constraint(equalTo: searchPanel.trailingAnchor),
            searchBox.bottomAnchor.constraint(equalTo: searchPanel.bottomAnchor),
            searchIcon.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 14),
            searchIcon.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),
            searchField.centerYAnchor.constraint(equalTo: searchBox.topAnchor, constant: barHeight / 2),
            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -10),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            searchScroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            searchScroll.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 4),
            searchScroll.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -4),
            searchScroll.bottomAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: -6),
            searchEmpty.centerXAnchor.constraint(equalTo: searchBox.centerXAnchor),
            searchEmpty.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8)
        ])
    }

    func canvasArea() -> Double {
        Double(canvas.bounds.width * canvas.bounds.height)
    }

    func setAnimateTreemap(_ enabled: Bool) {
        animateTreemap = enabled
    }

    private var motionAllowed: Bool {
        TreemapMotion.plays(
            enabled: animateTreemap,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            kind: .refresh
        )
    }

    func setWatches(_ watches: [GroupWatch]) {
        self.watches = watches
        paint.watches = watches
        canvas.paint = paint
        redraw()
    }

    func applyLayout(_ settings: AppSettings, resetPage: Bool) {
        animateTreemap = settings.animateTreemap
        paint.palette = TreemapPalette.resolved(settings.treemapPalette)
        paint.mode = TreemapColorMode.resolved(settings.treemapColorMode)
        canvas.paint = paint
        areaExponent = TreemapScale.clamped(settings.areaExponent)
        dynamicPageCount = settings.dynamicPageCount
        pageCoefficient = TreemapCount.clampedCoefficient(settings.pageCoefficient)
        fixedPageSize = settings.pageSize
        let next = resolvedPageSize()
        if resetPage {
            nav.reset(pageSize: next)
        } else if next != pageSize {
            nav.resizePage(to: next)
        }
        redraw()
    }

    private func resolvedPageSize() -> Int {
        guard dynamicPageCount else { return fixedPageSize }
        return TreemapCount.dynamicCount(area: canvasArea(), coefficient: pageCoefficient)
    }

    private func resizePageIfNeeded() {
        guard dynamicPageCount, !syncingPage else { return }
        let next = resolvedPageSize()
        guard next != pageSize else {
            onCanvasArea?(canvasArea())
            return
        }
        nav.resizePage(to: next)
        syncingPage = true
        redraw()
        syncingPage = false
    }

    private func showWatchMenu(for tile: DrawTile, event: NSEvent) {
        guard !tile.isOther, tile.id != "other" else { return }
        let existing = watches.first { $0.id == tile.id }
        let menu = NSMenu()
        if existing == nil {
            menu.addItem(watchItem(
                title: "Watch",
                id: tile.id,
                name: tile.name,
                color: GroupWatchPreset.noneID,
                outline: WatchOutline.stroke.rawValue,
                checked: false
            ))
        }
        let color = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        let colorMenu = NSMenu()
        colorMenu.addItem(watchColorItem(title: "None", id: tile.id, name: tile.name, color: GroupWatchPreset.noneID, checked: existing?.color == GroupWatchPreset.noneID))
        for preset in GroupWatchPreset.all {
            colorMenu.addItem(watchColorItem(
                title: preset.label,
                id: tile.id,
                name: tile.name,
                color: preset.id,
                checked: existing?.color == preset.id
            ))
        }
        color.submenu = colorMenu
        menu.addItem(color)
        let outline = NSMenuItem(title: "Outline", action: nil, keyEquivalent: "")
        let outlineMenu = NSMenu()
        for choice in [WatchOutline.none, .stroke, .thick] {
            outlineMenu.addItem(watchItem(
                title: choice.rawValue.prefix(1).uppercased() + choice.rawValue.dropFirst(),
                id: tile.id,
                name: tile.name,
                color: nil,
                outline: choice.rawValue,
                checked: existing?.outline == choice.rawValue
            ))
        }
        outline.submenu = outlineMenu
        menu.addItem(outline)
        if existing != nil {
            menu.addItem(.separator())
            let remove = watchItem(title: "Remove", id: tile.id, name: tile.name, color: nil, outline: nil, checked: false)
            (remove.representedObject as? WatchCommand)?.remove = true
            menu.addItem(remove)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: canvas)
    }

    private func watchColorItem(
        title: String,
        id: String,
        name: String,
        color: String,
        checked: Bool
    ) -> NSMenuItem {
        let item = watchItem(title: title, id: id, name: name, color: color, outline: nil, checked: checked)
        item.image = WatchColorDisc.image(for: color)
        return item
    }

    private func watchItem(
        title: String,
        id: String,
        name: String,
        color: String?,
        outline: String?,
        checked: Bool
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(applyWatchMenu(_:)), keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        item.representedObject = WatchCommand(id: id, name: name, color: color, outline: outline)
        return item
    }

    @objc private func applyWatchMenu(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? WatchCommand else { return }
        var next = watches
        if command.remove {
            _ = GroupWatchList.remove(&next, id: command.id)
            onWatches?(next)
            return
        }
        let result = GroupWatchList.upsert(&next, id: command.id, name: command.name, color: command.color, outline: command.outline)
        if result == .full {
            let alert = NSAlert()
            alert.messageText = "Watch list is full"
            alert.informativeText = GroupWatchList.fullMessage
            if let window {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
            return
        }
        onWatches?(next)
    }

    @objc private func showSettings() {
        onShowSettings?()
    }

    @objc private func toggleSearch() {
        if searchPanel.isHidden {
            openSearch()
        } else {
            closeSearch()
        }
    }

    private func openSearch() {
        hoverTip.hide()
        searchPanel.isHidden = false
        searchPanel.superview?.addSubview(searchPanel)
        refreshSearchResults()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectAll(nil)
    }

    private func closeSearch() {
        guard !searchPanel.isHidden else { return }
        searchPanel.isHidden = true
        hoverTip.hide()
        window?.makeFirstResponder(nil)
    }

    private func refreshSearchResults() {
        let previous = selectedSearchIdentity()
        searchHits = TreemapSearch.hits(matching: searchField.stringValue, groups: groups, mode: mode)
        searchSource.hits = searchHits
        searchTable.reloadData()
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let showEmpty = !query.isEmpty && searchHits.isEmpty
        searchEmpty.isHidden = !showEmpty
        searchScroll.isHidden = searchHits.isEmpty
        if searchHits.isEmpty {
            searchHeight?.constant = showEmpty ? 72 : 44
        } else {
            searchHeight?.constant = 52 + CGFloat(searchHits.count) * 40
        }
        guard !searchHits.isEmpty else { return }
        let index = previous.flatMap { identity in
            searchHits.firstIndex { searchIdentity($0) == identity }
        } ?? 0
        searchTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        searchTable.scrollRowToVisible(index)
    }

    private func selectedSearchIdentity() -> String? {
        let row = searchTable.selectedRow
        guard searchHits.indices.contains(row) else { return nil }
        return searchIdentity(searchHits[row])
    }

    private func searchIdentity(_ hit: TreemapSearchHit) -> String {
        "\(hit.groupID)#\(hit.memberPID.map(String.init) ?? "")"
    }

    @objc private func commitSearch() {
        let row = searchTable.selectedRow
        let index = searchHits.indices.contains(row) ? row : 0
        guard searchHits.indices.contains(index) else { return }
        reveal(searchHits[index])
    }

    private func moveSearch(_ delta: Int) {
        guard !searchHits.isEmpty else { return }
        let current = searchTable.selectedRow
        let base = current < 0 ? 0 : current
        let next = min(max(base + delta, 0), searchHits.count - 1)
        searchTable.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        searchTable.scrollRowToVisible(next)
    }

    private func reveal(_ hit: TreemapSearchHit) {
        let items = TreemapPaging.items(groups: groups, mode: mode)
        if let index = items.firstIndex(where: { $0.id == hit.groupID }) {
            let size = max(pageSize, 1)
            nav.jump(to: (index / size) * size, rememberForward: false)
        }
        if let pid = hit.memberPID,
           let member = groups.first(where: { $0.id == hit.groupID })?.members.first(where: { $0.pid == pid }) {
            detailGroupID = hit.groupID
            selectedMember = member
        } else if detailWindow?.isVisible == true {
            detailWindow?.close()
        }
        let opensDetail = hit.memberPID != nil
        closeSearch()
        redraw()
        canvas.pin(hit.groupID)
        if opensDetail {
            refreshDetail(bringForward: true)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        if (notification.object as? NSSearchField) === detailSearch {
            let next = detailSearch.stringValue
            if next != detailQuery {
                detailQuery = next
                applyCloseCommand(vacancySchedule.cancelForUser())
            }
            refreshDetail()
            return
        }
        guard (notification.object as? NSSearchField) === searchField else { return }
        refreshSearchResults()
    }

    private func openDetailSearch() {
        detailSearchRowHeight?.constant = 32
        detailSearch.isHidden = false
        detailWindow?.layoutIfNeeded()
        detailWindow?.makeFirstResponder(detailSearch)
    }

    private func closeDetailSearch() {
        let wasFiltering = !detailQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        detailQuery = ""
        detailSearch.stringValue = ""
        detailSearch.isHidden = true
        detailSearchRowHeight?.constant = 0
        if detailWindow?.firstResponder === detailSearch {
            detailWindow?.makeFirstResponder(detailTable)
        }
        if wasFiltering {
            applyCloseCommand(vacancySchedule.cancelForUser())
            refreshDetail()
        }
    }

    private func handleDetailEscape() -> Bool {
        switch ProcessListEscapeAction.resolve(
            contextMenuOpen: detailMenuOpen,
            filterOpen: (detailSearchRowHeight?.constant ?? 0) > 0
        ) {
        case .closeMenu:
            detailMenu.cancelTracking()
            return true
        case .closeFilter:
            closeDetailSearch()
            return true
        case .closeWindow:
            detailWindow?.performClose(nil)
            return true
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closeSearch()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            moveSearch(1)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            moveSearch(-1)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitSearch()
            return true
        }
        return false
    }

    private func installDetailWindow() {
        detailSearch.placeholderString = "Filter"
        detailSearch.delegate = self
        detailSearch.controlSize = .small
        detailSearch.focusRingType = .none
        detailSearch.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.hasVerticalScroller = true
        detailScroll.hasHorizontalScroller = true
        detailScroll.autohidesScrollers = true
        applyingColumnLayout = true
        let layout = columnStore.load()
        let sortable = Set(["memory", "cpu", "elapsed"])
        for id in layout.order {
            guard let spec = ProcessListColumns.specs.first(where: { $0.id == id }) else { continue }
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.title = spec.title
            column.minWidth = 48
            column.maxWidth = 2000
            column.width = CGFloat(layout.widths[spec.id] ?? 80)
            column.resizingMask = .userResizingMask
            if spec.id == "name" {
                detailTable.outlineTableColumn = column
            }
            if sortable.contains(spec.id) {
                column.sortDescriptorPrototype = NSSortDescriptor(key: spec.id, ascending: false)
            }
            detailTable.addTableColumn(column)
        }
        detailTable.indentationPerLevel = 16
        detailTable.autoresizesOutlineColumn = false
        detailTable.columnAutoresizingStyle = .noColumnAutoresizing
        detailTable.headerView = NSTableHeaderView()
        detailTable.usesAlternatingRowBackgroundColors = true
        detailTable.rowHeight = 22
        detailTable.allowsColumnReordering = true
        detailTable.allowsMultipleSelection = true
        detailTable.style = .fullWidth
        detailTable.dataSource = detailSource
        detailTable.delegate = detailSource
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(columnLayoutChanged(_:)),
            name: NSTableView.columnDidResizeNotification,
            object: detailTable
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(columnLayoutChanged(_:)),
            name: NSTableView.columnDidMoveNotification,
            object: detailTable
        )
        applyingColumnLayout = false
        detailScroll.documentView = detailTable
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitSelected), keyEquivalent: "")
        quitItem.target = self
        let forceItem = NSMenuItem(title: "Force Quit", action: #selector(forceQuitSelected), keyEquivalent: "")
        forceItem.target = self
        let infoItem = NSMenuItem(title: "Get Info", action: #selector(inspectSelected), keyEquivalent: "")
        infoItem.target = self
        detailMenu.addItem(copyMenuItem())
        detailMenu.addItem(.separator())
        detailMenu.addItem(infoItem)
        detailMenu.addItem(.separator())
        detailMenu.addItem(quitItem)
        detailMenu.addItem(forceItem)
        detailMenu.delegate = self
        detailTable.menu = detailMenu
        detailTable.target = self
        detailTable.doubleAction = #selector(inspectClickedRow)
        detailSource.onSort = { [weak self] key, ascending in
            guard let self else { return }
            let order: MemberOrder
            switch key {
            case "cpu": order = .cpu
            case "path": order = .path
            case "elapsed": order = .elapsed
            default: order = .memory
            }
            self.detailSortPinned = true
            self.detailSort = MemberSort(order: order, ascending: ascending)
            self.refreshDetail()
        }
        detailSource.onSelection = { [weak self] member in
            self?.selectedMember = member
            let enabled = member != nil
            self?.quitButton.isEnabled = enabled
            self?.forceButton.isEnabled = enabled
        }
        quitButton.target = self
        quitButton.action = #selector(quitSelected)
        quitButton.bezelStyle = .rounded
        quitButton.isEnabled = false
        forceButton.target = self
        forceButton.action = #selector(forceQuitSelected)
        forceButton.bezelStyle = .rounded
        forceButton.isEnabled = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 920, height: 420))
        let searchRow = NSView()
        searchRow.translatesAutoresizingMaskIntoConstraints = false
        searchRow.addSubview(detailSearch)
        quitButton.translatesAutoresizingMaskIntoConstraints = false
        forceButton.translatesAutoresizingMaskIntoConstraints = false
        detailEmpty.font = NSFont.systemFont(ofSize: 13)
        detailEmpty.textColor = .secondaryLabelColor
        detailEmpty.alignment = .center
        detailEmpty.translatesAutoresizingMaskIntoConstraints = false
        detailEmpty.isHidden = true
        root.addSubview(searchRow)
        root.addSubview(detailScroll)
        root.addSubview(detailEmpty)
        root.addSubview(quitButton)
        root.addSubview(forceButton)
        let searchRowHeight = searchRow.heightAnchor.constraint(equalToConstant: 0)
        detailSearchRowHeight = searchRowHeight
        NSLayoutConstraint.activate([
            searchRow.topAnchor.constraint(equalTo: root.topAnchor),
            searchRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            searchRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            searchRowHeight,
            detailSearch.leadingAnchor.constraint(equalTo: searchRow.leadingAnchor),
            detailSearch.trailingAnchor.constraint(equalTo: searchRow.trailingAnchor),
            detailSearch.centerYAnchor.constraint(equalTo: searchRow.centerYAnchor),
            forceButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            forceButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            quitButton.trailingAnchor.constraint(equalTo: forceButton.leadingAnchor, constant: -8),
            quitButton.centerYAnchor.constraint(equalTo: forceButton.centerYAnchor),
            detailScroll.topAnchor.constraint(equalTo: searchRow.bottomAnchor),
            detailScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            detailScroll.bottomAnchor.constraint(equalTo: quitButton.topAnchor, constant: -8),
            detailEmpty.centerXAnchor.constraint(equalTo: detailScroll.centerXAnchor),
            detailEmpty.centerYAnchor.constraint(equalTo: detailScroll.centerYAnchor),
            detailEmpty.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 20),
            detailEmpty.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20)
        ])
        let dialog = BackMouseWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        dialog.title = "Processes"
        dialog.minSize = NSSize(width: 520, height: 280)
        dialog.isReleasedWhenClosed = false
        dialog.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        dialog.contentView = root
        dialog.delegate = self
        dialog.onBackMouse = { [weak self] in self?.stepBack() }
        dialog.onForwardMouse = { [weak self] in self?.stepForward() ?? false }
        dialog.onFind = { [weak self] in self?.openDetailSearch() }
        dialog.onSettings = { [weak self] in self?.showSettings() }
        dialog.onCancel = { [weak self] in self?.handleDetailEscape() ?? false }
        detailWindow = dialog
    }

    @objc private func columnLayoutChanged(_ notification: Notification) {
        guard !applyingColumnLayout, (notification.object as? NSOutlineView) === detailTable else { return }
        var widths: [String: Double] = [:]
        for column in detailTable.tableColumns {
            widths[column.identifier.rawValue] = Double(column.width)
        }
        let order = detailTable.tableColumns.map { $0.identifier.rawValue }
        columnStore.save(ProcessListColumnLayout(order: order, widths: widths))
    }

    private var windowIsOnScreen: Bool {
        guard let window, window.isVisible, !window.isMiniaturized else { return false }
        return window.occlusionState.contains(.visible)
    }

    private func scheduleRefresh() {
        refreshTimer?.cancel()
        refreshTimer = nil
        guard !closed else { return }
        guard let seconds = BurstRefresh.refreshInterval(
            paused: paused,
            burstEnabled: burstEnabled,
            windowVisible: windowIsOnScreen
        ) else {
            return
        }
        let whole = Int(seconds)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(whole), repeating: .seconds(whole), leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            self?.reload(waitIfNeeded: false, automatic: true)
        }
        timer.resume()
        refreshTimer = timer
    }

    @objc private func toggleBurst() {
        burstEnabled.toggle()
        updateBurstButton()
        scheduleRefresh()
        if !paused, BurstRefresh.isSampling(enabled: burstEnabled, windowVisible: windowIsOnScreen) {
            reload(waitIfNeeded: false)
        }
    }

    @objc private func togglePause() {
        paused.toggle()
        if paused {
            pauseStampText = PauseStamp.text(Date())
        } else {
            pauseStampText = ""
        }
        updatePauseButton()
        scheduleRefresh()
        if !paused {
            reload(waitIfNeeded: false)
        }
    }

    private func updatePauseButton() {
        pauseButton.state = paused ? .on : .off
        let symbol = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        pauseButton.symbolConfiguration = symbol
        pauseButton.image = NSImage(
            systemSymbolName: paused ? "play.fill" : "pause.fill",
            accessibilityDescription: paused ? "Resume" : "Pause"
        )
        pauseButton.contentTintColor = .secondaryLabelColor
        pauseButton.setAccessibilityLabel(paused ? "Resume" : "Pause")
        pauseButton.toolTip = paused ? "Resume. Show the latest sample." : "Pause. Freeze this treemap."
        pauseStamp.stringValue = pauseStampText
        pauseStamp.isHidden = !paused
        stampWidth?.constant = paused ? 68 : 0
        pauseLeading?.constant = paused ? 6 : 0
        updateClusterWidth()
    }

    private func updateClusterWidth() {
        let modeWidth = ceil(max(modeControl.intrinsicContentSize.width, modeControl.fittingSize.width))
        let stamp: CGFloat = paused ? 68 : 0
        let stampGap: CGFloat = paused ? 6 : 0
        let width = ceil(stamp + stampGap + 28 + 4 + 28 + 4 + modeWidth + 12)
        trailingWidth?.constant = width
        guard let trailingCluster else { return }
        trailingCluster.layoutSubtreeIfNeeded()
        var frame = trailingCluster.frame
        frame.size.width = max(width, trailingCluster.fittingSize.width)
        frame.size.height = 22
        trailingCluster.frame = frame
        trailingCluster.window?.layoutIfNeeded()
    }

    private func updateBurstButton() {
        burstButton.state = burstEnabled ? .on : .off
        let symbol = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        burstButton.symbolConfiguration = symbol
        burstButton.image = NSImage(
            systemSymbolName: burstEnabled ? "flame.fill" : "flame",
            accessibilityDescription: burstEnabled ? "Burst on" : "Burst off"
        )
        burstButton.contentTintColor = burstEnabled ? .systemOrange : .secondaryLabelColor
        burstButton.layer?.backgroundColor = burstEnabled
            ? NSColor.systemOrange.withAlphaComponent(0.32).cgColor
            : NSColor.clear.cgColor
        burstButton.setAccessibilityLabel(burstEnabled ? "Burst on" : "Burst off")
        burstButton.setAccessibilityValue(burstEnabled ? "On" : "Off")
        burstButton.toolTip = burstEnabled
            ? "Burst is on. Refreshing every second. Click to stop."
            : "Burst. Refresh every second while this window is on screen."
    }

    @objc private func occlusionChanged(_ notification: Notification) {
        guard burstEnabled, !paused, (notification.object as? NSWindow) === window else { return }
        let resume = windowIsOnScreen && refreshTimer == nil
        scheduleRefresh()
        if resume { reload(waitIfNeeded: false) }
    }

    private func reload(waitIfNeeded: Bool, automatic: Bool = false) {
        guard !loading else { return }
        if automatic && paused { return }
        loading = true
        let previous = baseline
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                autoreleasepool {
                    ProcessSnapshotter.capture(previous: previous, waitIfNeeded: waitIfNeeded)
                }
            }.value
            self?.apply(snapshot, automatic: automatic)
        }
    }

    /// The groups from a treemap that is on screen. Nil when the window has no snapshot,
    /// so the history path scans once instead of reusing a stale list.
    func reusableGroups() -> [ProcessGroup]? {
        guard BurstRefresh.reusesSnapshotForHistory(paused: paused) else { return nil }
        let showing = window?.isVisible == true || detailWindow?.isVisible == true
        guard hasProcessSnapshot, showing else { return nil }
        return groups
    }

    private func apply(_ snapshot: ProcessSnapshot, automatic: Bool = false) {
        loading = false
        guard !closed else { return }
        if automatic && paused { return }
        let pending = afterLoad
        afterLoad = nil
        let visible = window?.isVisible == true
        let listVisible = detailWindow?.isVisible == true
        guard visible || listVisible || pending != nil else { return }
        groups = snapshot.groups
        hasProcessSnapshot = true
        baseline = snapshot.baseline
        if visible {
            let kind: TreemapMotion.Kind? = animateNextRefresh && motionAllowed ? .refresh : nil
            animateNextRefresh = true
            redraw(motion: kind)
        } else if listVisible {
            animateNextRefresh = true
            refreshDetail()
        }
        pending?()
    }

    private func redraw(motion: TreemapMotion.Kind? = nil, anchor: TreemapRect? = nil) {
        let items = TreemapPaging.items(groups: groups, mode: mode)
        let page = currentPage(items)
        if page.isEmpty, offset > 0 {
            nav.retreatFromEmpty()
            redraw()
            return
        }
        let total = items.reduce(0) { $0 + $1.value }
        canvas.update(
            page: page,
            mode: mode,
            total: total,
            exponent: areaExponent,
            motion: motion,
            anchor: anchor
        )
        refreshDetail()
        backButton.isEnabled = offset > 0
        rebuildCrumbs()
        navigationAccessory?.isHidden = offset == 0
        let value: String
        switch mode {
        case .memory:
            value = ByteFormat.string(groups.reduce(0) { $0 + $1.footprint })
        case .cpu:
            let cpu = groups.reduce(0) { $0 + ($1.cpuPercent ?? 0) }
            value = String(format: "%.1f%%", cpu)
        }
        let unreadable = groups.reduce(0) { $0 + $1.unreadableCount }
        window?.title = TreemapWindowTitle.text(total: value, unreadable: unreadable)
        onCanvasArea?(canvasArea())
        if !searchPanel.isHidden {
            refreshSearchResults()
        } else if let tile = canvas.hoveredTile(), let point = hoverScreenPoint {
            hoverTip.show(detailLine(for: tile), near: point)
        }
    }

    private func showHover(_ tile: DrawTile?, at point: NSPoint?) {
        guard searchPanel.isHidden else {
            hoverScreenPoint = point
            hoverTip.hide()
            return
        }
        guard let tile, let point else {
            hoverScreenPoint = nil
            hoverTip.hide()
            return
        }
        hoverScreenPoint = point
        hoverTip.show(detailLine(for: tile), near: point)
    }

    private func detailLine(for tile: DrawTile) -> String {
        let items = TreemapPaging.items(groups: groups, mode: mode)
        let total = items.reduce(0) { $0 + $1.value }
        let share = total > 0 ? tileValue(tile) / total * 100 : 0
        let match = pageMatch(tile)
        return TreemapHoverText.line(
            name: tile.name,
            valueText: tile.valueText,
            sharePercent: Int(share.rounded()),
            subtitle: executableSubtitle(for: tile),
            processCount: match?.childCount ?? tile.processCount,
            pid: match?.pid
        )
    }

    private func executableSubtitle(for tile: DrawTile) -> String? {
        guard let group = groups.first(where: { $0.id == tile.id }) else { return nil }
        let names = Set(group.members.compactMap(\.subtitle).filter { !$0.isEmpty })
        return names.count == 1 ? names.first : nil
    }

    private func tileValue(_ tile: DrawTile) -> Double {
        pageMatch(tile)?.value ?? 0
    }

    private func currentPage(_ items: [TreemapItem]) -> [TreemapItem] {
        TreemapPaging.page(items: items, offset: offset, pageSize: pageSize, watched: Set(watches.map(\.id)))
    }

    private func pageMatch(_ tile: DrawTile) -> TreemapItem? {
        let items = TreemapPaging.items(groups: groups, mode: mode)
        return currentPage(items).first { $0.id == tile.id }
    }

    private func rebuildCrumbs() {
        crumbStack.arrangedSubviews.forEach { view in
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let crumbs = TreemapPaging.breadcrumbs(offset: offset, pageSize: pageSize)
        for crumb in crumbs {
            let button = NSButton(title: crumb.title, target: self, action: #selector(crumbTapped(_:)))
            button.tag = crumb.offset
            button.isBordered = false
            button.font = NSFont.systemFont(ofSize: 12, weight: crumb.offset == offset ? .semibold : .regular)
            crumbStack.addArrangedSubview(button)
            if crumb.offset != crumbs.last?.offset {
                let separator = NSTextField(labelWithString: "/")
                separator.font = NSFont.systemFont(ofSize: 12)
                crumbStack.addArrangedSubview(separator)
            }
        }
    }

    private func refreshDetail(bringForward: Bool = false) {
        guard let dialog = detailWindow else { return }
        guard let id = detailGroupID else { return }
        let keep = pinnedPID ?? selectedMember?.pid
        pinnedPID = nil
        let members: [GroupMember]
        if id == Self.allProcessesGroupID {
            if !detailSortPinned {
                detailSort = MemberSort.matching(mode == .cpu ? .cpu : .memory)
            }
            members = allMembers()
            dialog.title = "Processes"
            applySortIndicator(detailSort)
        } else if let group = groups.first(where: { $0.id == id }) {
            if !detailSortPinned {
                detailSort = MemberSort.matching(mode == .cpu ? .cpu : .memory)
            }
            members = GroupDetail.presented(group.members, sort: detailSort)
            dialog.title = "\(group.name) · \(group.childCount) processes"
            applySortIndicator(detailSort)
        } else {
            members = []
        }
        detailSource.show(members, sort: detailSort, groupID: id, query: detailQuery)
        detailSource.suppressSelection = true
        detailTable.reloadData()
        detailSource.restoreExpansion(in: detailTable)
        detailSource.suppressSelection = false
        let filterActive = !detailQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let effect = ProcessListVacancy.resolve(remaining: members.count, filterActive: filterActive)
        applyVacancy(effect)
        if case .showList = effect {
            let revealed = keep.map { detailSource.reveal(pid: $0, in: detailTable) } ?? false
            if !revealed {
                selectedMember = nil
                quitButton.isEnabled = false
                forceButton.isEnabled = false
            }
        } else {
            selectedMember = nil
            quitButton.isEnabled = false
            forceButton.isEnabled = false
        }
        presentDetail(dialog, bringForward: bringForward)
    }

    /// 프로세스가 없으면 표 대신 안내를 두고, 3초 뒤 창을 닫는다. 검색으로 비면 닫지 않는다.
    private func applyVacancy(_ effect: ProcessListVacancyEffect) {
        switch effect {
        case .showList:
            detailEmpty.isHidden = true
            detailScroll.isHidden = false
        case .showNotice:
            detailEmpty.isHidden = false
            detailScroll.isHidden = true
        }
        applyCloseCommand(vacancySchedule.handle(effect))
    }

    private func applyCloseCommand(_ command: ProcessListCloseSchedule.Command) {
        switch command {
        case .arm(let after):
            guard vacancyTimer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + after, leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in
                self?.vacancyDelayElapsed()
            }
            timer.resume()
            vacancyTimer = timer
        case .cancel:
            vacancyTimer?.cancel()
            vacancyTimer = nil
        case .close:
            vacancyTimer = nil
            detailWindow?.close()
        case .none:
            break
        }
    }

    private func vacancyDelayElapsed() {
        vacancyTimer = nil
        applyCloseCommand(vacancySchedule.delayElapsed())
    }

    private func allMembers() -> [GroupMember] {
        var seen = Set<Int32>()
        var members: [GroupMember] = []
        for group in groups {
            for member in group.members where seen.insert(member.pid).inserted {
                members.append(member)
            }
        }
        return GroupDetail.presented(members, sort: detailSort)
    }

    /// The list is not a child of the treemap. Its frame is restored, and a second
    /// open brings the same window forward.
    private func presentDetail(_ dialog: NSWindow, bringForward: Bool) {
        if dialog.frameAutosaveName != "MemtreeProcessList" {
            let saved = UserDefaults.standard.object(forKey: "NSWindow Frame MemtreeProcessList") != nil
            if !saved, let parent = window {
                let size = dialog.frame.size
                let frame = parent.frame
                dialog.setFrameOrigin(NSPoint(
                    x: frame.midX - size.width / 2,
                    y: frame.midY - size.height / 2
                ))
            }
            dialog.setFrameAutosaveName("MemtreeProcessList")
        }
        switch ProcessListWindowPolicy.resolve(isOpen: dialog.isVisible) {
        case .create:
            WindowFront.bring(dialog, moveToActiveSpace: true)
        case .bringForward:
            if bringForward {
                WindowFront.bring(dialog, moveToActiveSpace: true)
            }
        }
    }

    private func applySortIndicator(_ sort: MemberSort) {
        let descriptor = NSSortDescriptor(key: sort.columnKey, ascending: sort.ascending)
        let current = detailTable.sortDescriptors.first
        if current?.key == descriptor.key && current?.ascending == descriptor.ascending { return }
        detailSource.suppressSortCallback = true
        detailTable.sortDescriptors = [descriptor]
        detailSource.suppressSortCallback = false
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === detailMenu { detailMenuOpen = true }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === detailMenu { detailMenuOpen = false }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === detailMenu else { return }
        let row = detailTable.clickedRow
        if row >= 0, detailSource.member(in: detailTable, at: row) != nil,
           !detailTable.selectedRowIndexes.contains(row) {
            detailTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let enabled = !selectedCopyRows().isEmpty
        menu.items.forEach { $0.isEnabled = enabled }
    }

    private func copyMenuItem() -> NSMenuItem {
        let menu = NSMenu()
        menu.addItem(copyItem("PID", action: #selector(copyPID)))
        menu.addItem(copyItem("Name", action: #selector(copyName)))
        menu.addItem(copyItem("Path", action: #selector(copyPath)))
        menu.addItem(copyItem("Command Line", action: #selector(copyCommandLine)))
        menu.addItem(copyItem("Subtree", action: #selector(copySubtree)))
        let item = NSMenuItem(title: "Copy", action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private func copyItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func selectedCopyRows() -> [Int] {
        let indexes = detailTable.selectedRowIndexes
        if !indexes.isEmpty {
            return indexes.sorted()
        }
        let clicked = detailTable.clickedRow
        return clicked >= 0 ? [clicked] : []
    }

    @objc private func copyPID() { copyRows(.pid) }
    @objc private func copyName() { copyRows(.name) }
    @objc private func copyPath() { copyRows(.path) }
    @objc private func copyCommandLine() { copyRows(.commandLine) }

    private func copyRows(_ field: ProcessCopyField) {
        let subjects = selectedCopyRows().compactMap { row in
            detailSource.member(in: detailTable, at: row).map(ProcessCopySubject.init)
        }
        writePasteboard(ProcessCopy.lines(subjects, field: field))
    }

    @objc private func copySubtree() {
        let nodes = selectedCopyRows().compactMap { detailSource.treeNode(in: detailTable, at: $0) }
        writePasteboard(ProcessCopy.subtrees(nodes))
    }

    private func writePasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @objc private func quitSelected() {
        confirmSignal(SIGTERM)
    }

    @objc private func inspectClickedRow() {
        guard let member = detailSource.member(in: detailTable, at: detailTable.clickedRow) else { return }
        ProcessInspectorController.show(pid: member.pid)
    }

    @objc private func inspectSelected() {
        guard let member = selectedMember else { return }
        ProcessInspectorController.show(pid: member.pid)
    }

    /// Esc closes search first, then the process list.
    private func handleEscape() -> Bool {
        switch TreemapEscapeAction.resolve(
            searchOpen: !searchPanel.isHidden,
            processListOpen: detailWindow?.isVisible == true
        ) {
        case .closeSearch:
            closeSearch()
            return true
        case .closeProcessList:
            detailWindow?.close()
            return true
        case nil:
            return false
        }
    }

    @objc private func forceQuitSelected() {
        confirmSignal(SIGKILL)
    }

    private func confirmSignal(_ signal: Int32) {
        guard let member = selectedMember, let dialog = detailWindow else { return }
        let forcing = signal == SIGKILL
        let alert = NSAlert()
        alert.alertStyle = forcing ? .critical : .warning
        alert.messageText = forcing ? "Force quit this process?" : "Quit this process?"
        var detail = "\(member.name)\nPID \(member.pid) · \(AccountName.display(uid: member.uid))"
        if forcing {
            detail += "\nUnsaved work may be lost."
        }
        alert.informativeText = detail
        alert.addButton(withTitle: forcing ? "Force Quit" : "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: dialog) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            switch ProcessSignal.send(pid: member.pid, signal: signal) {
            case .sent:
                self.reload(waitIfNeeded: false)
            case .rejected:
                self.presentSignalFailure("This process can't be quit.", on: dialog)
            case .failed(let message):
                self.presentSignalFailure(message, on: dialog)
            }
        }
    }

    private func presentSignalFailure(_ message: String, on dialog: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "Couldn't quit"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: dialog) { _ in }
    }

    private func stepBack() {
        if detailWindow?.isVisible == true {
            detailWindow?.close()
            return
        }
        goBack()
    }

    @discardableResult
    private func stepForward() -> Bool {
        if detailWindow?.isVisible == true { return false }
        let anchor = canvas.otherTileRect()
        guard nav.goForward() else { return false }
        redraw(motion: motionAllowed ? .drill : nil, anchor: anchor)
        return true
    }

    @objc private func goBack() {
        guard nav.goBack() else { return }
        redraw(motion: motionAllowed ? .back : nil)
    }

    @objc private func crumbTapped(_ sender: NSButton) {
        let forward = sender.tag > offset
        let anchor = forward ? canvas.otherTileRect() : nil
        nav.jump(to: sender.tag)
        redraw(motion: motionAllowed ? (forward ? .drill : .back) : nil, anchor: anchor)
    }

    @objc private func modeChanged() {
        mode = modeControl.selectedSegment == 1 ? .cpu : .memory
        nav.reset()
        if mode == .cpu, baseline == nil, !paused {
            animateNextRefresh = false
            reload(waitIfNeeded: true)
        }
        redraw()
    }

    private func drill() {
        let anchor = canvas.otherTileRect()
        nav.drill()
        redraw(motion: motionAllowed ? .drill : nil, anchor: anchor)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window, burstEnabled, !paused else { return }
        scheduleRefresh()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window, burstEnabled, !paused else { return }
        scheduleRefresh()
        if windowIsOnScreen { reload(waitIfNeeded: false) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window?.collectionBehavior.remove(.moveToActiveSpace)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window?.collectionBehavior.insert(.fullScreenPrimary)
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === detailWindow {
            applyCloseCommand(vacancySchedule.cancelForUser())
            detailEmpty.isHidden = true
            detailScroll.isHidden = false
            detailGroupID = nil
            detailSortPinned = false
            detailSource.reset()
            return
        }
        closed = true
        paused = false
        burstEnabled = false
        canvas.stopMotion()
        refreshTimer?.cancel()
        refreshTimer = nil
        hoverTip.hide()
        detailGroupID = nil
        detailSource.reset()
        detailWindow?.close()
        groups = []
        hasProcessSnapshot = false
        baseline = nil
        ProcessPresentationCache.shared.removeAll()
        canvas.update(page: [], mode: .memory, total: 0)
        onClose?()
        onClose = nil
        malloc_zone_pressure_relief(malloc_default_zone(), 0)
    }
}


enum TreemapShortcutMenu {
    @MainActor
    static func install() {
        let app = NSApplication.shared
        let main = app.mainMenu ?? NSMenu()
        // Accessory apps have no visible menu bar. This hidden Edit menu lets
        // AppKit dispatch ⌘C, ⌘A, and ⌘F through the responder chain. Without
        // Copy and Select All, a selected label in the info window ignores them.
        let editMenu = main.items.first { $0.title == "Edit" }?.submenu ?? {
            let menu = NSMenu(title: "Edit")
            let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
            return menu
        }()
        add(editMenu, title: "Copy", action: #selector(NSText.copy(_:)), key: "c")
        add(editMenu, title: "Select All", action: #selector(NSText.selectAll(_:)), key: "a")
        let findSelector = #selector(BackMouseWindow.performMemtreeFind(_:))
        if !editMenu.items.contains(where: { $0.action == findSelector }) {
            editMenu.addItem(NSMenuItem(title: "Find", action: findSelector, keyEquivalent: "f"))
        }
        app.mainMenu = main
    }

    @MainActor
    private static func add(_ menu: NSMenu, title: String, action: Selector, key: String) {
        if menu.items.contains(where: { $0.action == action && $0.keyEquivalent == key }) { return }
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menu.addItem(item)
    }
}

final class BackMouseWindow: NSWindow {
    var onBackMouse: (() -> Void)?
    var onForwardMouse: (() -> Bool)?
    var onFind: (() -> Void)?
    var onSettings: (() -> Void)?
    var onCancel: (() -> Bool)?
    private var capturedButton: Int?

    // Subviews swallow otherMouseDown, so intercept buttons at the window.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .otherMouseDown:
            if let command = TreemapPointerCommand.resolveMouseButton(event.buttonNumber), handlePointer(command) {
                capturedButton = event.buttonNumber
                return
            }
        case .otherMouseUp, .otherMouseDragged:
            if event.buttonNumber == capturedButton {
                if event.type == .otherMouseUp { capturedButton = nil }
                return
            }
        case .swipe:
            if let command = TreemapPointerCommand.resolveSwipe(deltaX: event.deltaX), handlePointer(command) {
                return
            }
        case .keyDown:
            // Tables and the search field eat Esc before keyDown reaches the window.
            if event.keyCode == TreemapKeyCommand.escape, handleShortcut(event) {
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    override func swipe(with event: NSEvent) {
        if let command = TreemapPointerCommand.resolveSwipe(deltaX: event.deltaX), handlePointer(command) {
            return
        }
        super.swipe(with: event)
    }

    private func handlePointer(_ command: TreemapPointerCommand) -> Bool {
        switch command {
        case .back:
            guard onBackMouse != nil else { return false }
            onBackMouse?()
            return true
        case .forward:
            return onForwardMouse?() ?? false
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, closes(event) == .commandW {
            performClose(nil)
            return true
        }
        if handleShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    private func closes(_ event: NSEvent) -> PanelCloseCommand? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return PanelCloseCommand.resolve(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            command: flags.contains(.command),
            option: flags.contains(.option),
            control: flags.contains(.control),
            shift: flags.contains(.shift)
        )
    }

    override func keyDown(with event: NSEvent) {
        if handleShortcut(event) { return }
        super.keyDown(with: event)
    }

    @objc func performMemtreeFind(_ sender: Any?) {
        onFind?()
    }

    private func handleShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch TreemapKeyCommand.resolve(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            command: flags.contains(.command),
            option: flags.contains(.option),
            control: flags.contains(.control),
            shift: flags.contains(.shift)
        ) {
        case .find:
            guard let onFind else { return false }
            onFind()
            return true
        case .settings:
            guard let onSettings else { return false }
            onSettings()
            return true
        case .cancel:
            return onCancel?() ?? false
        case nil:
            return false
        }
    }
}

private final class WatchCommand: NSObject {
    let id: String
    let name: String
    let color: String?
    let outline: String?
    var remove = false

    init(id: String, name: String, color: String?, outline: String?) {
        self.id = id
        self.name = name
        self.color = color
        self.outline = outline
    }
}

final class TreemapCanvasView: NSView {
    var onSelectOther: (() -> Void)?
    var onSelectGroup: ((String) -> Void)?
    var onHover: ((DrawTile?, NSPoint?) -> Void)?
    var onPointerDown: ((NSPoint) -> Bool)?
    var onRightClick: ((DrawTile, NSEvent) -> Void)?
    var paint = TreemapPaint.classic
    var onCanvasResize: (() -> Void)?
    private var lastCanvasSize: CGSize = .zero
    private var page: [TreemapItem] = []
    private var tiles: [DrawTile] = []
    private var painted: [DrawTile] = []
    private var mode: TreemapMode = .memory
    private var exponent = TreemapScale.exponent
    private var hoveredID: String?
    private var pinnedID: String?
    private var motion: Motion?
    private var motionProgress: Double = 0
    private var measuredWindowRadius: CGFloat?
    private var attemptedCornerSample = false
    // The display link is created and invalidated on the main thread. deinit is nonisolated.
    nonisolated(unsafe) private var motionLink: CADisplayLink?
    private let motionTarget = MotionLinkTarget()

    private struct Motion {
        var from: [DrawTile]
        var to: [DrawTile]
        var kind: TreemapMotion.Kind
        var anchor: TreemapRect?
        var started: CFTimeInterval
    }

    override var isFlipped: Bool { false }

    deinit {
        motionLink?.invalidate()
    }

    func otherTileRect() -> TreemapRect? {
        displayedTiles().first { $0.isOther }?.rect
    }

    func stopMotion() {
        motion = nil
        motionProgress = 0
        motionLink?.invalidate()
        motionLink = nil
    }

    func update(
        page: [TreemapItem],
        mode: TreemapMode,
        total: Double,
        exponent: Double = TreemapScale.exponent,
        motion kind: TreemapMotion.Kind? = nil,
        anchor: TreemapRect? = nil
    ) {
        self.page = page
        self.mode = mode
        self.exponent = TreemapScale.clamped(exponent)
        _ = total
        let next = layoutTiles()
        let from = displayedTiles()
        if let kind, TreemapMotion.needsMotion(from: from, to: next) {
            let resolved: TreemapRect?
            switch kind {
            case .drill:
                resolved = anchor
            case .back:
                resolved = next.first { $0.isOther }?.rect ?? anchor
            case .refresh:
                resolved = nil
            }
            motion = Motion(from: from, to: next, kind: kind, anchor: resolved, started: 0)
            motionProgress = 0
            startLink()
        } else {
            stopMotion()
            tiles = next
            painted = next
        }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let next = layoutTiles()
        if var motion {
            motion.to = next
            if motion.kind == .back {
                motion.anchor = next.first { $0.isOther }?.rect ?? motion.anchor
            }
            self.motion = motion
        } else {
            tiles = next
            painted = next
        }
        needsDisplay = true
        guard bounds.size != lastCanvasSize else { return }
        lastCanvasSize = bounds.size
        onCanvasResize?()
    }

    private func layoutTiles() -> [DrawTile] {
        guard bounds.width > 1, bounds.height > 1 else { return [] }
        return TreemapRenderer.tiles(
            page: page,
            mode: mode,
            in: TreemapRect(x: 0, y: 0, width: Double(bounds.width), height: Double(bounds.height)),
            exponent: exponent
        )
    }

    private func bottomCornerRadius() -> CGFloat {
        let radius = windowRadius()
        guard window != nil else {
            return CGFloat(TreemapCorners.bottomRadius(windowRadius: Double(radius), margin: 0))
        }
        let frame = convert(bounds, to: nil)
        let margin = min(frame.minX, frame.minY)
        return CGFloat(TreemapCorners.bottomRadius(windowRadius: Double(radius), margin: Double(margin)))
    }

    /// Samples the window curve once. A failed sample keeps the macOS 26 fallback, which is not zero.
    private func windowRadius() -> CGFloat {
        if let measuredWindowRadius { return measuredWindowRadius }
        if !attemptedCornerSample, let window, window.isVisible, window.windowNumber > 0 {
            attemptedCornerSample = true
            if let sampled = WindowCornerRadius.sample(of: window) {
                measuredWindowRadius = sampled
                return sampled
            }
        }
        return CGFloat(CornerCurve.fallbackRadius)
    }

    private func displayedTiles() -> [DrawTile] {
        painted.isEmpty ? tiles : painted
    }

    private func startLink() {
        guard motionLink == nil else { return }
        motionTarget.view = self
        let link = displayLink(target: motionTarget, selector: #selector(MotionLinkTarget.step(_:)))
        link.add(to: .main, forMode: .common)
        motionLink = link
    }

    fileprivate func stepAnimation(timestamp: CFTimeInterval) {
        guard var motion else {
            stopMotion()
            return
        }
        if motion.started == 0 {
            motion.started = timestamp
            self.motion = motion
        }
        let progress = min(1, (timestamp - motion.started) / TreemapMotion.duration)
        motionProgress = progress
        if TreemapMotion.isFinished(progress) {
            tiles = motion.to
            painted = motion.to
            stopMotion()
        }
        needsDisplay = true
    }

    func pin(_ id: String?) {
        pinnedID = id
        needsDisplay = true
    }

    func hoveredTile() -> DrawTile? {
        guard let hoveredID else { return nil }
        return displayedTiles().first { $0.id == hoveredID }
    }

    func clearHover() {
        guard hoveredID != nil else { return }
        hoveredID = nil
        needsDisplay = true
        onHover?(nil, nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if tiles.isEmpty, motion == nil { 
            let laid = layoutTiles()
            tiles = laid
            painted = laid
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if let motion {
            let progress = motion.started == 0 ? 0 : motionProgress
            let frames = TreemapMotion.frames(
                from: motion.from,
                to: motion.to,
                progress: progress,
                kind: motion.kind,
                anchor: motion.anchor
            )
            TreemapRenderer.draw(
                frames,
                in: context,
                canvas: bounds.size,
                dark: dark,
                labels: true,
                bottomCornerRadius: bottomCornerRadius(),
                style: paint
            )
            painted = frames.filter { $0.opacity > 0.05 }.map(\.tile)
        } else {
            TreemapRenderer.draw(
                tiles,
                in: context,
                canvas: bounds.size,
                dark: dark,
                bottomCornerRadius: bottomCornerRadius(),
                style: paint
            )
            painted = tiles
        }
        mark(pinnedID, in: context)
        if hoveredID != pinnedID {
            mark(hoveredID, in: context)
        }
    }

    private func mark(_ id: String?, in context: CGContext) {
        guard let id, let tile = tiles.first(where: { $0.id == id }) else { return }
        let tileRect = CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height)
        guard let shape = TreemapHighlight.shape(
            tile: tileRect,
            canvas: bounds.size,
            cornerRadius: bottomCornerRadius()
        ) else { return }
        // Drawn after the tile clip is restored, so the stroke is not cut by the canvas path.
        let path = TreemapRenderer.cornerPath(
            shape.rect,
            bottomLeft: shape.bottomLeft,
            bottomRight: shape.bottomRight
        )
        let accent = NSColor.controlAccentColor
        context.saveGState()
        context.setFillColor(accent.withAlphaComponent(0.28).cgColor)
        context.addPath(path)
        context.fillPath()
        context.setStrokeColor(accent.cgColor)
        context.setLineWidth(TreemapHighlight.lineWidth)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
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

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let screen = window?.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
        setHovered(tile(at: convert(event.locationInWindow, from: nil)), screenPoint: screen)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(nil, screenPoint: nil)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let tile = tile(at: convert(event.locationInWindow, from: nil)), !tile.isOther, tile.id != "other" else { return }
        onRightClick?(tile, event)
    }

    override func mouseDown(with event: NSEvent) {
        if onPointerDown?(event.locationInWindow) == true { return }
        guard let tile = tile(at: convert(event.locationInWindow, from: nil)) else {
            if pinnedID != nil { pin(nil) }
            return
        }
        switch TreemapTileClick.resolve(clickCount: event.clickCount, isOther: tile.isOther) {
        case .select:
            pin(tile.id)
        case .drillOther:
            pin(nil)
            onSelectOther?()
        case .openGroup:
            pin(tile.id)
            onSelectGroup?(tile.id)
        case nil:
            break
        }
    }

    private func tile(at point: CGPoint) -> DrawTile? {
        displayedTiles().first { tile in
            CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height).contains(point)
        }
    }

    private func setHovered(_ tile: DrawTile?, screenPoint: NSPoint?) {
        let newID = tile?.id
        if hoveredID != newID {
            hoveredID = newID
            needsDisplay = true
        }
        onHover?(tile, screenPoint)
    }
}

@MainActor
private final class DetailNode: NSObject {
    let node: ProcessTreeNode
    let children: [DetailNode]
    weak var parent: DetailNode?
    var member: GroupMember { node.member }

    init(_ node: ProcessTreeNode) {
        self.node = node
        children = node.children.map(DetailNode.init)
        super.init()
        for child in children {
            child.parent = self
        }
    }
}

@MainActor
private final class DetailOutlineSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onSelection: ((GroupMember?) -> Void)?
    var onSort: ((String, Bool) -> Void)?
    var suppressSortCallback = false
    var suppressSelection = false
    private var groupID: String?
    private var roots: [DetailNode] = []
    private var byPID: [Int32: DetailNode] = [:]
    private var expanded = Set<Int32>()
    private var savedExpansion: Set<Int32>?

    func show(_ members: [GroupMember], sort: MemberSort, groupID: String, query: String) {
        let groupChanged = self.groupID != groupID
        if groupChanged {
            self.groupID = groupID
            savedExpansion = nil
        }
        let built = ProcessTree.build(members, sort: sort)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if groupChanged {
            expanded = ProcessTree.initiallyExpanded(built)
        }
        if searching {
            if savedExpansion == nil { savedExpansion = expanded }
            let filtered = ProcessTreeFilter.keepingMatches(built, query: query)
            roots = filtered.map(DetailNode.init)
            expanded = ProcessTree.expandablePIDs(filtered)
        } else {
            if let saved = savedExpansion {
                expanded = saved
                savedExpansion = nil
            }
            roots = built.map(DetailNode.init)
        }
        reindex()
    }

    func reset() {
        groupID = nil
        roots = []
        byPID = [:]
        expanded.removeAll()
        savedExpansion = nil
    }

    func restoreExpansion(in outline: NSOutlineView) {
        expand(roots, in: outline)
    }

    @discardableResult
    func reveal(pid: Int32, in outline: NSOutlineView) -> Bool {
        guard let node = byPID[pid] else { return false }
        var chain: [DetailNode] = []
        var cursor = node.parent
        while let current = cursor {
            chain.append(current)
            cursor = current.parent
        }
        for ancestor in chain.reversed() {
            expanded.insert(ancestor.member.pid)
            outline.expandItem(ancestor)
        }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return false }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        return true
    }

    func member(in outline: NSOutlineView, at row: Int) -> GroupMember? {
        guard row >= 0, let node = outline.item(atRow: row) as? DetailNode else { return nil }
        return node.member
    }

    func treeNode(in outline: NSOutlineView, at row: Int) -> ProcessTreeNode? {
        guard row >= 0, let node = outline.item(atRow: row) as? DetailNode else { return nil }
        return node.node
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? DetailNode else { return roots.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? DetailNode else { return roots[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? DetailNode else { return false }
        return !node.children.isEmpty
    }

    /// Double-clicking a header boundary asks for a width that fits the visible cells.
    func outlineView(_ outlineView: NSOutlineView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
        guard outlineView.tableColumns.indices.contains(column) else { return 80 }
        let tableColumn = outlineView.tableColumns[column]
        let id = tableColumn.identifier.rawValue
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let headerFont = NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        let bodyAttributes: [NSAttributedString.Key: Any] = [.font: font]
        let headerAttributes: [NSAttributedString.Key: Any] = [.font: headerFont]
        var width = (tableColumn.title as NSString).size(withAttributes: headerAttributes).width + 16
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? DetailNode else { continue }
            let expanded = node.node.children.isEmpty || outlineView.isItemExpanded(node)
            let text = fitText(node, column: id, expanded: expanded) as NSString
            var rowWidth = text.size(withAttributes: bodyAttributes).width + 20
            if id == "name" {
                rowWidth += CGFloat(outlineView.level(forRow: row) + 1) * outlineView.indentationPerLevel + 8
            }
            width = max(width, rowWidth)
        }
        return min(max(width, 48), 640)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? DetailNode else { return nil }
        let identifier = tableColumn?.identifier ?? NSUserInterfaceItemIdentifier("name")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView ?? {
            let created = NSTableCellView()
            let field = NSTextField(labelWithString: "")
            field.lineBreakMode = .byTruncatingMiddle
            field.translatesAutoresizingMaskIntoConstraints = false
            created.identifier = identifier
            created.addSubview(field)
            created.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: created.leadingAnchor, constant: 4),
                field.trailingAnchor.constraint(equalTo: created.trailingAnchor, constant: -4),
                field.centerYAnchor.constraint(equalTo: created.centerYAnchor)
            ])
            return created
        }()
        let expanded = node.node.children.isEmpty || outlineView.isItemExpanded(node)
        if let field = cell.textField {
            switch identifier.rawValue {
            case "memory":
                show(ProcessTreeMeterFormat.memory(node.node, expanded: expanded), in: field)
            case "cpu":
                show(ProcessTreeMeterFormat.cpu(node.node, expanded: expanded), in: field)
            default:
                field.stringValue = text(node, column: identifier.rawValue)
            }
            field.lineBreakMode = .byTruncatingTail
        }
        if identifier.rawValue == "name" {
            cell.toolTip = node.member.subtitle
        }
        return cell
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let outline = notification.object as? NSOutlineView, let node = node(from: notification) else { return }
        expanded.insert(node.member.pid)
        reloadRow(of: node, in: outline)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard let outline = notification.object as? NSOutlineView, let node = node(from: notification) else { return }
        expanded.remove(node.member.pid)
        reloadRow(of: node, in: outline)
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !suppressSortCallback, let descriptor = outlineView.sortDescriptors.first, let key = descriptor.key else { return }
        onSort?(key, descriptor.ascending)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelection, let outline = notification.object as? NSOutlineView else { return }
        onSelection?(member(in: outline, at: outline.selectedRow))
    }

    private func reloadRow(of node: DetailNode, in outline: NSOutlineView) {
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.reloadData(
            forRowIndexes: IndexSet(integer: row),
            columnIndexes: IndexSet(integersIn: 0..<outline.tableColumns.count)
        )
    }

    private func expand(_ nodes: [DetailNode], in outline: NSOutlineView) {
        for node in nodes where expanded.contains(node.member.pid) {
            outline.expandItem(node)
            expand(node.children, in: outline)
        }
    }

    private func reindex() {
        var index: [Int32: DetailNode] = [:]
        func walk(_ nodes: [DetailNode]) {
            for node in nodes {
                index[node.member.pid] = node
                walk(node.children)
            }
        }
        walk(roots)
        byPID = index
    }

    private func node(from notification: Notification) -> DetailNode? {
        if let node = notification.userInfo?["NSObject"] as? DetailNode { return node }
        return notification.userInfo?.values.compactMap { $0 as? DetailNode }.first
    }

    private func show(_ meter: ProcessTreeMeter, in field: NSTextField) {
        guard let aggregate = meter.aggregate else {
            field.stringValue = meter.primary
            return
        }
        let text = NSMutableAttributedString(
            string: meter.primary + "  ",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.labelColor
            ]
        )
        text.append(NSAttributedString(
            string: aggregate,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        ))
        field.attributedStringValue = text
    }

    private func text(_ node: DetailNode, column: String) -> String {
        switch column {
        case "pid":
            return String(node.member.pid)
        case "user":
            return AccountName.display(uid: node.member.uid)
        case "elapsed":
            return ElapsedFormat.string(since: node.member.startedAt)
        default:
            return node.member.name
        }
    }

    private func fitText(_ node: DetailNode, column: String, expanded: Bool) -> String {
        switch column {
        case "memory":
            let meter = ProcessTreeMeterFormat.memory(node.node, expanded: expanded)
            return meter.aggregate.map { "\(meter.primary)  \($0)" } ?? meter.primary
        case "cpu":
            let meter = ProcessTreeMeterFormat.cpu(node.node, expanded: expanded)
            return meter.aggregate.map { "\(meter.primary)  \($0)" } ?? meter.primary
        default:
            return text(node, column: column)
        }
    }
}

@MainActor
enum WindowCornerRadius {
    /// The window's own pixels. This does not read the private corner-radius key.
    static func sample(of window: NSWindow) -> CGFloat? {
        guard let image = WindowImage.capture(window) else { return nil }
        let scale = Double(image.width) / Double(window.frame.width)
        guard scale.isFinite, scale > 0 else { return nil }
        guard let radius = CornerCurve.radius(crossings: WindowImage.cornerCrossings(image)) else { return nil }
        let points = radius / scale
        guard points > 0.5 else { return nil }
        return CGFloat(points)
    }
}

@MainActor
private enum WindowImage {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func capture(_ window: NSWindow) -> CGImage? {
        guard let symbol = dlsym(
            dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
            "CGWindowListCreateImage"
        ) else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // IncludingWindow, and BoundsIgnoreFraming | NominalResolution, so the sample is in points.
        let image = capture(.null, 1 << 3, CGWindowID(window.windowNumber), (1 << 0) | (1 << 4))
        return image?.takeRetainedValue()
    }

    /// How many pixels inward each column stays clear, starting at the bottom-left corner.
    static func cornerCrossings(_ image: CGImage) -> [Int] {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return [] }
        let width = image.width
        let height = image.height
        guard width > 8, height > 8 else { return [] }
        let bytesPerPixel = max(1, image.bitsPerPixel / 8)
        let alphaIndex = CornerCurve.alphaByteIndex(bitmapInfo: image.bitmapInfo.rawValue, bytesPerPixel: bytesPerPixel)
        let length = CFDataGetLength(data)
        let limit = min(36, width, height)
        var crossings: [Int] = []
        crossings.reserveCapacity(limit)
        for x in 0..<limit {
            var crossing = 0
            for y in 0..<limit {
                let offset = (height - 1 - y) * image.bytesPerRow + x * bytesPerPixel + alphaIndex
                guard offset >= 0, offset < length else { break }
                if Double(bytes[offset]) / 255 > 0.5 {
                    crossing = y
                    break
                }
                crossing = y + 1
            }
            crossings.append(crossing)
        }
        return crossings
    }
}

private final class MotionLinkTarget: NSObject {
    weak var view: TreemapCanvasView?

    @objc func step(_ link: CADisplayLink) {
        let timestamp = link.timestamp
        let view = view
        MainActor.assumeIsolated {
            view?.stepAnimation(timestamp: timestamp)
        }
    }
}

@MainActor
private final class HoverTip {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")

    init() {
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .withinWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 6
        background.layer?.masksToBounds = true
        background.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: background.topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -4)
        ])
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        panel.contentView = background
    }

    func show(_ text: String, near point: NSPoint) {
        label.stringValue = text
        let measured = (text as NSString).size(withAttributes: [.font: label.font as Any])
        let size = NSSize(width: min(ceil(measured.width) + 16, 640), height: ceil(measured.height) + 8)
        var origin = NSPoint(x: point.x + 14, y: point.y - size.height - 6)
        if let visible = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            if origin.x + size.width > visible.maxX {
                origin.x = max(visible.minX, visible.maxX - size.width - 4)
            }
            if origin.y < visible.minY {
                origin.y = point.y + 16
            }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

@MainActor
private final class SearchResultSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var hits: [TreemapSearchHit] = []

    func numberOfRows(in tableView: NSTableView) -> Int {
        hits.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("hit")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? SearchHitCell ?? SearchHitCell()
        cell.identifier = identifier
        cell.show(hits[row])
        return cell
    }
}

private final class SearchHitCell: NSTableCellView {
    private let titleField = NSTextField(labelWithString: "")
    private let subtitleField = NSTextField(labelWithString: "")
    private let valueField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleField.font = .systemFont(ofSize: 13, weight: .medium)
        titleField.lineBreakMode = .byTruncatingTail
        subtitleField.font = .systemFont(ofSize: 11)
        subtitleField.textColor = .secondaryLabelColor
        subtitleField.lineBreakMode = .byTruncatingMiddle
        valueField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        valueField.alignment = .right
        valueField.setContentHuggingPriority(.required, for: .horizontal)
        valueField.setContentCompressionResistancePriority(.required, for: .horizontal)
        for field in [titleField, subtitleField, valueField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
        }
        NSLayoutConstraint.activate([
            valueField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            valueField.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: valueField.leadingAnchor, constant: -8),
            titleField.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            subtitleField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            subtitleField.trailingAnchor.constraint(lessThanOrEqualTo: valueField.leadingAnchor, constant: -8),
            subtitleField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show(_ hit: TreemapSearchHit) {
        titleField.stringValue = hit.title
        subtitleField.stringValue = hit.subtitle
        valueField.stringValue = hit.valueText
    }
}

/// 제목 막대 아이콘. 평소에는 기호만 보이고, 마우스를 올리거나 누를 때만 은은한 판이 생긴다.
private final class TitlebarIconButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        focusRingType = .none
        let icon = CenteredIconCell()
        icon.imagePosition = .imageOnly
        icon.isBordered = false
        icon.imageScaling = .scaleNone
        icon.highlightsBy = []
        cell = icon
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
        syncHover()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            hovered = false
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override var isHighlighted: Bool {
        didSet {
            if isHighlighted != oldValue {
                needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let pressed = isHighlighted || (cell?.isHighlighted ?? false)
        if hovered || pressed {
            let alpha: CGFloat = pressed ? 0.16 : 0.08
            NSColor.labelColor.withAlphaComponent(alpha).setFill()
            let plate = bounds.insetBy(dx: 1, dy: 1)
            NSBezierPath(roundedRect: plate, xRadius: 5, yRadius: 5).fill()
        }
        super.draw(dirtyRect)
    }

    private func syncHover() {
        guard let window else { return }
        let mouse = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let inside = bounds.contains(mouse)
        if inside != hovered {
            hovered = inside
            needsDisplay = true
        }
    }
}

/// 기호 그림의 경계 상자를 버튼 한가운데에 둔다.
private final class CenteredIconCell: NSButtonCell {
    override func imageRect(forBounds rect: NSRect) -> NSRect {
        let size = image?.size ?? .zero
        guard size.width > 0, size.height > 0 else { return rect }
        return NSRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    override func drawImage(_ image: NSImage, withFrame frame: NSRect, in controlView: NSView) {
        super.drawImage(image, withFrame: imageRect(forBounds: controlView.bounds), in: controlView)
    }
}

/// 검색·설정 버튼의 세로 중심을 왼쪽 초록 창 단추에 맞춘다.
private final class TitlebarIconHost: NSView {
    var centerConstraints: [NSLayoutConstraint] = []

    override func layout() {
        super.layout()
        guard bounds.height > 0, let window, let zoom = window.standardWindowButton(.zoomButton) else { return }
        let zoomBox = convert(zoom.bounds, from: zoom)
        let delta = zoomBox.midY - bounds.midY
        var changed = false
        for constraint in centerConstraints where abs(constraint.constant - delta) > 0.25 {
            constraint.constant = delta
            changed = true
        }
        if changed {
            super.layout()
        }
    }
}

/// 검색 글자를 칸 높이의 한가운데에 둔다. 베젤은 그리지 않는다.
private final class CenteredSearchCell: NSSearchFieldCell {
    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        verticallyCentered(super.searchTextRect(forBounds: rect), in: rect)
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        verticallyCentered(super.titleRect(forBounds: rect), in: rect)
    }

    private func verticallyCentered(_ text: NSRect, in bounds: NSRect) -> NSRect {
        var text = text
        let delta = (bounds.height - text.height) / 2
        guard delta > 0 else { return text }
        text.origin.y = bounds.origin.y + delta
        return text
    }
}

/// 검색 막대 배경. 면은 20% 투명하고, 굵은 외곽선만 그린다. 클릭은 뒤로 통과하지 않는다.
private final class SearchChrome: NSView {
    var interactiveViews: [NSView] = []
    var onMouseDown: (() -> Void)?

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for child in subviews.reversed() where !child.isHidden {
            guard let hit = child.hitTest(local) else { continue }
            if interactiveViews.contains(where: { hit === $0 || hit.isDescendant(of: $0) }) {
                return hit
            }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 12
        let line: CGFloat = 3
        let rect = bounds.insetBy(dx: line, dy: line)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius - line, yRadius: radius - line)
        NSColor(calibratedWhite: 0.16, alpha: 0.8).setFill()
        path.fill()
        NSColor(calibratedWhite: 0.92, alpha: 1).setStroke()
        path.lineWidth = line
        path.stroke()
    }
}
