import AppKit
import MemtreeCore

@MainActor
final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var uiTimer: DispatchSourceTimer?
    private var historyTimer: DispatchSourceTimer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var previousTicks: CPUTicks?
    private var latest: HostSnapshot?
    private let history: HistoryStore
    private let groupsStore: GroupSeriesStore
    private var groupCaptureInFlight = false
    private let settingsStore: SettingsStore
    private var settings: AppSettings
    private var treemap: TreemapWindowController?
    private var settingsWindow: SettingsWindowController?
    private var wakeObserver: NSObjectProtocol?
    private let updateState = UpdateState(defaults: .standard)
    private let updateNotices = UpdateNotifications()
    private var updateTimer: DispatchSourceTimer?
    private var updateInFlight = false
    private var availableUpdate: (version: String, url: URL)?
    private let treemapHotKey = TreemapHotKey()
    /// What the status item shows now. Redrawing the image makes the system recomposite the
    /// menu bar, so an unchanged reading is left alone.
    private var shownImageKey: String?
    private var shownToolTip: String?

    override init() {
        let support = AppPaths.supportDirectory()
        history = HistoryStore(directory: support)
        groupsStore = GroupSeriesStore(directory: support)
        settingsStore = SettingsStore(defaults: .standard)
        settings = settingsStore.load()
        super.init()
    }

    func start() {
        updateNotices.onOpen = { [weak self] in
            self?.showUpdate()
        }
        updateNotices.start()
        availableUpdate = settings.checkForUpdates ? updateState.pending(current: AppVersion.current) : nil
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageOnly
        item.button?.imageScaling = .scaleNone
        item.button?.target = self
        item.button?.action = #selector(handleClick(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.refreshMenu()
        }
        source.resume()
        pressureSource = source

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshMenu()
                self?.scheduleUpdateCheck()
            }
        }

        refreshMenu()
        recordHistory()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.refreshMenu()
        }
        scheduleUITimer()
        scheduleHistoryTimer()
        scheduleUpdateCheck()
        treemapHotKey.onPress = { [weak self] in
            self?.openTreemap()
        }
        treemapHotKey.update(settingsStore.loadTreemapHotKey())
        Task { await self.considerNotice(.launch) }
    }

    private static func readingImage(top: String, bottom: String?, tint: NSColor?, symbolName: String?) -> NSImage {
        let base = NSFont.systemFont(ofSize: 11, weight: .bold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11) } ?? base
        let color = tint ?? NSColor.black
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let topText = top as NSString
        let bottomText = (bottom ?? "") as NSString
        let topSize = topText.size(withAttributes: attributes)
        let bottomSize = bottom == nil ? NSSize.zero : bottomText.size(withAttributes: attributes)
        let digitWidth = ("100" as NSString).size(withAttributes: attributes).width
        let textWidth = ceil(max(digitWidth, topSize.width, bottomSize.width))
        let textHeight = bottom == nil ? topSize.height : topSize.height + bottomSize.height - 2
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let symbol = symbolName.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(symbolConfig)
        }
        let symbolSize = symbol?.size ?? .zero
        let iconInkRight = symbol?.alignmentRect.maxX ?? 0
        let textX = symbol == nil ? 0 : iconInkRight + 1
        let column = max(topSize.width, bottomSize.width)
        let width = ceil(max(symbolSize.width, textX + max(column, textWidth)))
        let height = ceil(max(textHeight, symbolSize.height))
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            if let symbol {
                let iconY = (height - symbolSize.height) / 2
                symbol.draw(in: NSRect(x: 0, y: iconY, width: symbolSize.width, height: symbolSize.height))
            }
            let blockHeight = bottom == nil ? topSize.height : topSize.height + bottomSize.height - 2
            let textY = (height - blockHeight) / 2
            let topY = bottom == nil ? textY : textY + bottomSize.height - 2
            topText.draw(
                at: NSPoint(x: textX + column - topSize.width, y: topY),
                withAttributes: attributes
            )
            if bottom != nil {
                bottomText.draw(
                    at: NSPoint(x: textX + column - bottomSize.width, y: textY),
                    withAttributes: attributes
                )
            }
            return true
        }
        image.isTemplate = tint == nil
        image.accessibilityDescription = bottom.map { "Memory \(top), CPU \($0)" } ?? "Memory \(top)"
        return image
    }

    private func scheduleUITimer() {
        uiTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .seconds(settings.refreshSeconds),
            repeating: .seconds(settings.refreshSeconds),
            leeway: .seconds(1)
        )
        timer.setEventHandler { [weak self] in
            self?.refreshMenu()
        }
        timer.resume()
        uiTimer = timer
    }

    private func scheduleHistoryTimer() {
        historyTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(60), repeating: .seconds(60), leeway: .seconds(10))
        timer.setEventHandler { [weak self] in
            self?.refreshMenu()
            self?.recordHistory()
        }
        timer.resume()
        historyTimer = timer
    }

    private func refreshMenu() {
        guard let snapshot = HostSampler.snapshot(previousCPU: previousTicks) else {
            statusItem?.button?.contentTintColor = nil
            statusItem?.button?.title = ""
            statusItem?.button?.image = Self.readingImage(top: "–", bottom: nil, tint: nil, symbolName: menuSymbolName())
            statusItem?.button?.toolTip = "Couldn't read memory."
            shownImageKey = nil
            shownToolTip = nil
            return
        }
        previousTicks = snapshot.cpuTicks
        latest = snapshot
        let title = StatusFormat.menuTitle(
            percent: snapshot.percent,
            cpu: snapshot.cpuPercent,
            showCPU: settings.showCPU
        )
        let lines = title.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let tint: NSColor?
        switch snapshot.pressure {
        case .normal:
            tint = nil
        case .warning:
            tint = .systemOrange
        case .urgent:
            tint = .systemRed
        }
        let symbolName = menuSymbolName()
        let imageKey = "\(title)|\(String(describing: tint))|\(symbolName ?? "")"
        if imageKey != shownImageKey {
            statusItem?.button?.contentTintColor = nil
            statusItem?.button?.title = ""
            statusItem?.button?.image = Self.readingImage(
                top: lines.first ?? "–",
                bottom: lines.count > 1 ? lines[1] : nil,
                tint: tint,
                symbolName: symbolName
            )
            shownImageKey = imageKey
        }
        let minutes = history.samples(bucket: .oneMinute)
        let fives = history.samples(bucket: .fiveMinute)
        var tip = StatusFormat.tooltip(
            snapshot,
            previousMinute: minutes.dropLast().last,
            recentFive: fives.last
        )
        if let update = availableUpdate {
            tip += "\nUpdate available: \(update.version)"
        }
        if tip != shownToolTip {
            statusItem?.button?.toolTip = tip
            shownToolTip = tip
        }
    }

    private func menuSymbolName() -> String? {
        guard settings.showMenuIcon else { return nil }
        return MenuIcons.resolved(settings.menuIcon).symbolName
    }

    private func recordHistory() {
        guard let latest else { return }
        history.record(HistorySample(snapshot: latest))
        recordGroups()
    }

    /// Group samples are due every five minutes, and only from this history path.
    /// The 5/8/10 second menu tick does not call here, and a minute that is not due
    /// does not walk processes.
    private func recordGroups() {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        guard groupsStore.isDue(nowMs: nowMs) else {
            groupsStore.flushIfPending()
            return
        }
        if let reused = treemap?.reusableGroups() {
            groupsStore.record(reused.map(GroupObservation.init(group:)), nowMs: nowMs)
            return
        }
        guard !groupCaptureInFlight else { return }
        groupCaptureInFlight = true
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                ProcessSnapshotter.capture(previous: nil, waitIfNeeded: true)
            }.value
            let observations = snapshot.groups.map { GroupObservation(group: $0) }
            let stamped = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.groupCaptureInFlight = false
                self.groupsStore.record(observations, nowMs: stamped)
            }
        }
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true
        if secondary {
            let menu = makeMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
        } else {
            openTreemap()
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        if let update = availableUpdate {
            menu.addItem(item("Update Available: \(update.version)…", action: #selector(showUpdate)))
            menu.addItem(.separator())
        }
        menu.addItem(item("Open Treemap", action: #selector(openTreemap)))
        menu.addItem(item("Refresh Now", action: #selector(refreshNow)))
        menu.addItem(.separator())
        menu.addItem(checkedItem("Show: Memory", action: #selector(showMemoryOnly), on: !settings.showCPU))
        menu.addItem(checkedItem("Show: Memory + CPU", action: #selector(showMemoryAndCPU), on: settings.showCPU))
        menu.addItem(.separator())
        for seconds in [5, 8, 10] {
            menu.addItem(
                checkedItem(
                    "Refresh every \(seconds)s",
                    action: #selector(selectInterval(_:)),
                    on: settings.refreshSeconds == seconds,
                    tag: seconds
                )
            )
        }
        menu.addItem(.separator())
        menu.addItem(item("Settings…", action: #selector(openSettings)))
        menu.addItem(item("Check for Updates…", action: #selector(checkForUpdatesNow)))
        menu.addItem(checkedItem("Start at Login", action: #selector(toggleLogin), on: LoginItem.isEnabled))
        menu.addItem(item("Quit", action: #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func checkedItem(_ title: String, action: Selector, on: Bool, tag: Int = 0) -> NSMenuItem {
        let item = item(title, action: action)
        item.state = on ? .on : .off
        item.tag = tag
        return item
    }

    @objc func openTreemap() {
        if let treemap, let window = treemap.window {
            switch TreemapMenu.action(for: TreemapWindowProbe.visibility(of: window)) {
            case .open:
                break
            case .close:
                window.performClose(nil)
                return
            case .moveToActiveSpace:
                treemap.show(moveToActiveSpace: true)
                return
            case .revealFullScreen:
                treemap.show(moveToActiveSpace: false)
                return
            }
        }
        makeTreemap().show()
    }

    func open(_ url: URL) {
        switch AppLink.parse(url) {
        case .treemap(let cpu):
            showTreemap(cpu: cpu)
        case .processList(let pid):
            showProcessList(pid: pid)
        }
    }

    /// Shows the treemap in the requested mode. Unlike a menu bar click, this does not close it.
    private func showTreemap(cpu: Bool) {
        ensureTreemap().present(mode: cpu ? .cpu : .memory)
    }

    private func showProcessList(pid: Int32?) {
        ensureTreemap().openLinkedProcessList(pid: pid)
    }

    private func ensureTreemap() -> TreemapWindowController {
        if let treemap { return treemap }
        return makeTreemap()
    }

    private func makeTreemap() -> TreemapWindowController {
        let controller = TreemapWindowController()
        controller.onClose = { [weak self] in
            self?.treemap = nil
        }
        controller.onShowSettings = { [weak self] in
            self?.openSettings()
        }
        controller.onCanvasArea = { [weak self] area in
            self?.settingsWindow?.setCanvasArea(area)
        }
        controller.applyLayout(settings, resetPage: false)
        controller.setWatches(settingsStore.loadWatches())
        controller.onWatches = { [weak self] watches in
            self?.applyWatches(watches)
        }
        treemap = controller
        return controller
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let controller = SettingsWindowController()
            controller.onChange = { [weak self] settings in
                self?.apply(settings)
            }
            controller.onHotKey = { [weak self] combo in
                self?.settingsStore.saveTreemapHotKey(combo)
                self?.treemapHotKey.update(combo)
            }
            controller.onWatches = { [weak self] watches in
                self?.applyWatches(watches)
            }
            settingsWindow = controller
        }
        settingsWindow?.show(
            settings,
            watches: settingsStore.loadWatches(),
            hotKey: settingsStore.loadTreemapHotKey(),
            canvasArea: treemap?.canvasArea() ?? 0,
            near: treemap?.window
        )
        Task { await self.refreshUpdateHint() }
    }

    private func apply(_ next: AppSettings) {
        let intervalChanged = next.refreshSeconds != settings.refreshSeconds
        let updatesChanged = next.checkForUpdates != settings.checkForUpdates
        let notifyTurnedOn = next.notifyWhenAvailable && !settings.notifyWhenAvailable
        let notifyTurnedOff = settings.notifyWhenAvailable && !next.notifyWhenAvailable
        let checksTurnedOn = next.checkForUpdates && !settings.checkForUpdates
        let resetPage = next.pageSize != settings.pageSize || next.dynamicPageCount != settings.dynamicPageCount
        let layoutChanged = resetPage
            || next.pageCoefficient != settings.pageCoefficient
            || next.areaExponent != settings.areaExponent
        let styleChanged = next.treemapPalette != settings.treemapPalette || next.treemapColorMode != settings.treemapColorMode
        settings = next
        settingsStore.save(next)
        if updatesChanged {
            availableUpdate = next.checkForUpdates ? updateState.pending(current: AppVersion.current) : nil
            scheduleUpdateCheck()
        }
        if intervalChanged {
            scheduleUITimer()
        }
        if notifyTurnedOn {
            Task { await self.considerNotice(.toggleEnabled) }
        } else if checksTurnedOn && next.notifyWhenAvailable {
            Task { await self.considerNotice(.launch) }
        } else if notifyTurnedOff {
            Task { await self.refreshUpdateHint() }
        }
        refreshMenu()
        treemap?.setAnimateTreemap(next.animateTreemap)
        if layoutChanged || styleChanged {
            treemap?.applyLayout(next, resetPage: resetPage)
        }
    }

    private func applyWatches(_ watches: [GroupWatch]) {
        settingsStore.saveWatches(watches)
        treemap?.setWatches(watches)
        settingsWindow?.setWatches(watches)
    }

    @objc private func refreshNow() {
        refreshMenu()
    }

    @objc private func showMemoryOnly() {
        settings.showCPU = false
        settingsStore.save(settings)
        refreshMenu()
    }

    @objc private func showMemoryAndCPU() {
        settings.showCPU = true
        settingsStore.save(settings)
        refreshMenu()
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        settings.refreshSeconds = sender.tag
        settingsStore.save(settings)
        scheduleUITimer()
    }

    @objc private func toggleLogin() {
        if let message = LoginItem.toggle() {
            let alert = NSAlert()
            alert.messageText = "Start at Login"
            alert.informativeText = message
            alert.runModal()
        }
    }

    // MARK: Updates

    private func scheduleUpdateCheck() {
        updateTimer?.cancel()
        updateTimer = nil
        guard settings.checkForUpdates else { return }
        let now = Date()
        let delay = max(updateState.nextCheck(now: now).timeIntervalSince(now), 60)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + delay, leeway: .seconds(600))
        timer.setEventHandler { [weak self] in
            self?.runUpdateCheck(manual: false)
        }
        timer.resume()
        updateTimer = timer
    }

    private func runUpdateCheck(manual: Bool) {
        guard !updateInFlight else { return }
        updateInFlight = true
        let current = AppVersion.current
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let status = UpdateChecker.check(current: current)
            Task { @MainActor in
                self?.finishUpdateCheck(status, manual: manual)
            }
        }
    }

    private func finishUpdateCheck(_ status: UpdateStatus, manual: Bool) {
        updateInFlight = false
        updateState.record(status, at: Date())
        switch status {
        case .available(let version, let url):
            availableUpdate = (version, url)
        case .upToDate, .noRelease:
            availableUpdate = nil
        case .failed:
            break
        }
        refreshMenu()
        if manual {
            showUpdateResult(status)
        } else if case .available = status {
            Task { await self.considerNotice(.automaticCheck) }
        }
        scheduleUpdateCheck()
    }

    private func showUpdateResult(_ status: UpdateStatus) {
        let alert = NSAlert()
        alert.messageText = "Check for Updates"
        switch status {
        case .upToDate:
            alert.informativeText = "memtree \(AppVersion.current) is the latest release."
        case .noRelease:
            alert.informativeText = "No release has been published yet. You have memtree \(AppVersion.current)."
        case .failed(let reason):
            alert.informativeText = "Couldn't check for updates: \(reason)"
        case .available:
            showUpdate()
            return
        }
        NSApp.activate()
        alert.runModal()
    }

    @objc private func checkForUpdatesNow() {
        runUpdateCheck(manual: true)
    }

    @objc private func showUpdate() {
        guard let update = availableUpdate else { return }
        let alert = NSAlert()
        alert.messageText = "memtree \(update.version) is available"
        let homebrew = InstallSource.current() == .homebrew
        if homebrew {
            alert.informativeText = "You have \(AppVersion.current). memtree was installed with Homebrew. Run this in Terminal:\n\n\(UpdateConfig.brewUpgradeCommand)"
            alert.addButton(withTitle: "Copy Command")
            alert.addButton(withTitle: "Release Page")
            alert.addButton(withTitle: "Close")
        } else {
            alert.informativeText = "You have \(AppVersion.current). Download the new Memtree.app.zip from the release page. Nothing is installed automatically."
            alert.addButton(withTitle: "Release Page")
            alert.addButton(withTitle: "Close")
        }
        NSApp.activate()
        let response = alert.runModal()
        if homebrew {
            if response == .alertFirstButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(UpdateConfig.brewUpgradeCommand, forType: .string)
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(update.url)
            }
        } else if response == .alertFirstButtonReturn {
            NSWorkspace.shared.open(update.url)
        }
        rememberGuideShown()
    }

    private func rememberGuideShown() {
        let action = UpdateNotice.decide(noticeRequest(.manualGuideShown, permission: .notDetermined))
        if let version = UpdateNotice.versionToRemember(action, queued: false) {
            updateState.rememberNotified(version: version)
        }
    }

    private func noticeRequest(
        _ occasion: UpdateNoticeOccasion,
        permission: UpdateNotificationAuthorization
    ) -> UpdateNoticeRequest {
        UpdateNoticeRequest(
            installed: AppVersion.current,
            latest: availableUpdate?.version,
            lastNotified: updateState.lastNotifiedVersion,
            checksEnabled: settings.checkForUpdates,
            notifyEnabled: settings.notifyWhenAvailable,
            permission: permission,
            occasion: occasion,
            permissionAskedVersion: updateState.permissionAskedVersion
        )
    }

    private func considerNotice(_ occasion: UpdateNoticeOccasion) async {
        let permission = await updateNotices.authorization()
        let request = noticeRequest(occasion, permission: permission)
        let action = UpdateNotice.decide(request)
        await performNotice(action, request: request)
    }

    private func performNotice(_ action: UpdateNoticeAction, request: UpdateNoticeRequest) async {
        switch action {
        case .none, .denied:
            await refreshUpdateHint()
        case .requestPermission(let asked):
            if let asked {
                updateState.rememberPermissionAsked(version: asked)
            }
            let permission = await updateNotices.request()
            let next = UpdateNotice.followUp(request, permission: permission)
            await performNotice(next, request: request)
        case .queue(let version):
            let queued = await updateNotices.queue(version: version, source: InstallSource.current())
            if let remembered = UpdateNotice.versionToRemember(action, queued: queued) {
                updateState.rememberNotified(version: remembered)
            }
        case .recordShown:
            if let remembered = UpdateNotice.versionToRemember(action, queued: false) {
                updateState.rememberNotified(version: remembered)
            }
        }
    }

    private func refreshUpdateHint() async {
        let permission = await updateNotices.authorization()
        let hint = UpdateNotice.settingsHint(notifyEnabled: settings.notifyWhenAvailable, permission: permission)
        settingsWindow?.setUpdateNotificationHint(hint)
    }

    @objc private func quit() {
        uiTimer?.cancel()
        updateTimer?.cancel()
        historyTimer?.cancel()
        pressureSource?.cancel()
        NSApp.terminate(nil)
    }
}
