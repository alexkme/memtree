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
    private let settingsStore: SettingsStore
    private var settings: AppSettings
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    private var treemap: TreemapWindowController?
    private var wakeObserver: NSObjectProtocol?

    override init() {
        history = HistoryStore(directory: AppPaths.supportDirectory())
        settingsStore = SettingsStore(defaults: .standard)
        settings = settingsStore.load()
        super.init()
    }

    func start() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = font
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
            }
        }

        refreshMenu()
        recordHistory()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.refreshMenu()
        }
        scheduleUITimer()
        scheduleHistoryTimer()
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
            statusItem?.button?.title = "—"
            statusItem?.button?.toolTip = "메모리 정보를 읽지 못했습니다."
            return
        }
        previousTicks = snapshot.cpuTicks
        latest = snapshot
        let title = StatusFormat.menuTitle(
            percent: snapshot.percent,
            cpu: snapshot.cpuPercent,
            showCPU: settings.showCPU
        )
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        switch snapshot.pressure {
        case .normal:
            break
        case .warning:
            attributes[.foregroundColor] = NSColor.systemOrange
        case .urgent:
            attributes[.foregroundColor] = NSColor.systemRed
        }
        statusItem?.button?.attributedTitle = NSAttributedString(string: title, attributes: attributes)
        let minutes = history.samples(bucket: .oneMinute)
        let fives = history.samples(bucket: .fiveMinute)
        statusItem?.button?.toolTip = StatusFormat.tooltip(
            snapshot,
            previousMinute: minutes.dropLast().last,
            recentFive: fives.last
        )
    }

    private func recordHistory() {
        guard let latest else { return }
        history.record(HistorySample(snapshot: latest))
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
        menu.addItem(item("트리맵 열기", action: #selector(openTreemap)))
        menu.addItem(item("지금 새로고침", action: #selector(refreshNow)))
        menu.addItem(.separator())
        menu.addItem(checkedItem("표시: 메모리만", action: #selector(showMemoryOnly), on: !settings.showCPU))
        menu.addItem(checkedItem("표시: 메모리+CPU", action: #selector(showMemoryAndCPU), on: settings.showCPU))
        menu.addItem(.separator())
        for seconds in [5, 8, 10] {
            menu.addItem(
                checkedItem(
                    "갱신 간격 \(seconds)초",
                    action: #selector(selectInterval(_:)),
                    on: settings.refreshSeconds == seconds,
                    tag: seconds
                )
            )
        }
        menu.addItem(.separator())
        menu.addItem(checkedItem("로그인 시 시작", action: #selector(toggleLogin), on: LoginItem.isEnabled))
        menu.addItem(item("종료", action: #selector(quit), key: "q"))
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
        if let treemap, treemap.window?.isVisible == true {
            treemap.show()
            return
        }
        let controller = TreemapWindowController()
        controller.onClose = { [weak self] in
            self?.treemap = nil
        }
        treemap = controller
        controller.show()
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
            alert.messageText = "로그인 시 시작"
            alert.informativeText = message
            alert.runModal()
        }
    }

    @objc private func quit() {
        uiTimer?.cancel()
        historyTimer?.cancel()
        pressureSource?.cancel()
        NSApp.terminate(nil)
    }
}
