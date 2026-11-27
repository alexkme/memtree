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
    private var treemap: TreemapWindowController?
    private var settingsWindow: SettingsWindowController?
    private var wakeObserver: NSObjectProtocol?

    override init() {
        history = HistoryStore(directory: AppPaths.supportDirectory())
        settingsStore = SettingsStore(defaults: .standard)
        settings = settingsStore.load()
        super.init()
    }

    func start() {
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
        statusItem?.button?.contentTintColor = nil
        statusItem?.button?.title = ""
        statusItem?.button?.image = Self.readingImage(
            top: lines.first ?? "–",
            bottom: lines.count > 1 ? lines[1] : nil,
            tint: tint,
            symbolName: menuSymbolName()
        )
        let minutes = history.samples(bucket: .oneMinute)
        let fives = history.samples(bucket: .fiveMinute)
        statusItem?.button?.toolTip = StatusFormat.tooltip(
            snapshot,
            previousMinute: minutes.dropLast().last,
            recentFive: fives.last
        )
    }

    private func menuSymbolName() -> String? {
        guard settings.showMenuIcon else { return nil }
        return MenuIcons.resolved(settings.menuIcon).symbolName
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
        if let treemap, treemap.window?.isVisible == true {
            treemap.show()
            return
        }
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
        treemap = controller
        controller.show()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let controller = SettingsWindowController()
            controller.onChange = { [weak self] settings in
                self?.apply(settings)
            }
            settingsWindow = controller
        }
        settingsWindow?.show(settings, canvasArea: treemap?.canvasArea() ?? 0, near: treemap?.window)
    }

    private func apply(_ next: AppSettings) {
        let intervalChanged = next.refreshSeconds != settings.refreshSeconds
        let resetPage = next.pageSize != settings.pageSize || next.dynamicPageCount != settings.dynamicPageCount
        let layoutChanged = resetPage
            || next.pageCoefficient != settings.pageCoefficient
            || next.areaExponent != settings.areaExponent
        settings = next
        settingsStore.save(next)
        if intervalChanged {
            scheduleUITimer()
        }
        refreshMenu()
        if layoutChanged {
            treemap?.applyLayout(next, resetPage: resetPage)
        }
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

    @objc private func quit() {
        uiTimer?.cancel()
        historyTimer?.cancel()
        pressureSource?.cancel()
        NSApp.terminate(nil)
    }
}
