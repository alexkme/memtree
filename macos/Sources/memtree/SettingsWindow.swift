import AppKit
import MemtreeCore

@MainActor
final class SettingsWindowController: NSWindowController, NSToolbarDelegate {
    var onChange: ((AppSettings) -> Void)?
    var onHotKey: ((HotKeyCombo?) -> Void)?
    var onWatches: (([GroupWatch]) -> Void)?

    private var settings = AppSettings.default
    private var watches: [GroupWatch] = []
    private var applying = false
    private var canvasArea: Double = 0
    private var pageStacks: [NSToolbarItem.Identifier: NSStackView] = [:]
    private var currentTab: NSToolbarItem.Identifier = .settingsAbout
    private let tip = InstantTip()
    private var tipTrackers: [InstantTipTracker] = []
    private let displayControl = NSSegmentedControl(
        labels: ["Memory", "Memory + CPU"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let intervalControl = NSSegmentedControl(
        labels: ["5s", "8s", "10s"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let countControl = NSSegmentedControl(
        labels: TreemapPaging.pageSizeChoices.map(String.init),
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let paletteControl = NSSegmentedControl(
        labels: TreemapPalette.shipped.map(\.title),
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let colorModeControl = NSSegmentedControl(
        labels: ["Category", "Distinct"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let iconToggle = NSButton(checkboxWithTitle: "Show", target: nil, action: nil)
    private let dynamicToggle = NSButton(checkboxWithTitle: "Fit to window", target: nil, action: nil)
    private let updateToggle = NSButton(checkboxWithTitle: "Once a day", target: nil, action: nil)
    private let notifyToggle = NSButton(checkboxWithTitle: "Notify when available", target: nil, action: nil)
    private let notifyHint = NSTextField(wrappingLabelWithString: "")
    private let animationToggle = NSButton(checkboxWithTitle: "On", target: nil, action: nil)
    private let watchStack = NSStackView()
    private var iconButtons: [NSButton] = []
    private let scaleSlider = NSSlider(
        value: TreemapScale.controlValue(forExponent: TreemapScale.exponent),
        minValue: TreemapScale.minimumExponent,
        maxValue: TreemapScale.maximumExponent,
        target: nil,
        action: nil
    )
    private let coefficientSlider = NSSlider(
        value: TreemapCount.coefficient,
        minValue: TreemapCount.minimumCoefficient,
        maxValue: TreemapCount.maximumCoefficient,
        target: nil,
        action: nil
    )
    private let scaleValue = NSTextField(labelWithString: "")
    private let coefficientValue = NSTextField(labelWithString: "")
    private let countPreview = NSTextField(wrappingLabelWithString: "")
    private let shortcutRecorder = ShortcutRecorder()
    private let intervals = [5, 8, 10]

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        window.title = "Settings"
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        self.init(window: window)
        build()
    }

    func show(
        _ settings: AppSettings,
        watches: [GroupWatch],
        hotKey: HotKeyCombo?,
        canvasArea: Double,
        near parent: NSWindow?
    ) {
        applying = true
        self.settings = settings
        self.watches = watches
        self.canvasArea = canvasArea
        displayControl.selectedSegment = settings.showCPU ? 1 : 0
        intervalControl.selectedSegment = intervals.firstIndex(of: settings.refreshSeconds) ?? 1
        let sizes = TreemapPaging.pageSizeChoices
        countControl.selectedSegment = sizes.firstIndex(of: settings.pageSize) ?? 0
        iconToggle.state = settings.showMenuIcon ? .on : .off
        dynamicToggle.state = settings.dynamicPageCount ? .on : .off
        updateToggle.state = settings.checkForUpdates ? .on : .off
        notifyToggle.state = settings.notifyWhenAvailable ? .on : .off
        animationToggle.state = settings.animateTreemap ? .on : .off
        let paletteID = TreemapPalette.resolved(settings.treemapPalette).id
        paletteControl.selectedSegment = TreemapPalette.shipped.firstIndex { $0.id == paletteID } ?? 0
        colorModeControl.selectedSegment = TreemapColorMode.resolved(settings.treemapColorMode) == .distinct ? 1 : 0
        scaleSlider.doubleValue = TreemapScale.controlValue(forExponent: settings.areaExponent)
        coefficientSlider.doubleValue = TreemapCount.clampedCoefficient(settings.pageCoefficient)
        shortcutRecorder.setCombo(hotKey)
        showNumbers()
        refreshIcons()
        refreshCountState()
        rebuildWatches()
        applying = false
        present(near: parent)
    }

    func setCanvasArea(_ area: Double) {
        canvasArea = area
        refreshCountPreview()
    }

    func setWatches(_ watches: [GroupWatch]) {
        self.watches = watches
        rebuildWatches()
    }

    private func present(near parent: NSWindow?) {
        guard let window else { return }
        if !window.isVisible {
            var origin: NSPoint
            let size = window.frame.size
            if let parent {
                origin = NSPoint(
                    x: parent.frame.midX - size.width / 2,
                    y: parent.frame.maxY - size.height - 72
                )
            } else {
                origin = .zero
            }
            if parent == nil {
                window.center()
            } else if let screen = parent?.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
                origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
                window.setFrameOrigin(origin)
            }
        }
        WindowFront.bring(window)
    }

    private func build() {
        guard let content = window?.contentView else { return }
        displayControl.target = self
        displayControl.action = #selector(displayChanged)
        displayControl.controlSize = .small
        intervalControl.target = self
        intervalControl.action = #selector(intervalChanged)
        intervalControl.controlSize = .small
        countControl.target = self
        countControl.action = #selector(countChanged)
        countControl.controlSize = .small
        paletteControl.target = self
        paletteControl.action = #selector(paletteChanged)
        paletteControl.controlSize = .small
        paletteControl.segmentDistribution = .fillEqually
        paletteControl.translatesAutoresizingMaskIntoConstraints = false
        paletteControl.widthAnchor.constraint(equalToConstant: 336).isActive = true
        colorModeControl.target = self
        colorModeControl.action = #selector(colorModeChanged)
        colorModeControl.controlSize = .small
        iconToggle.target = self
        iconToggle.action = #selector(iconToggleChanged)
        dynamicToggle.target = self
        dynamicToggle.action = #selector(dynamicChanged)
        updateToggle.target = self
        updateToggle.action = #selector(updateToggleChanged)
        notifyToggle.target = self
        notifyToggle.action = #selector(notifyToggleChanged)
        notifyHint.font = NSFont.systemFont(ofSize: 12)
        notifyHint.textColor = .secondaryLabelColor
        notifyHint.preferredMaxLayoutWidth = 320
        notifyHint.isHidden = true
        animationToggle.target = self
        animationToggle.action = #selector(animationToggleChanged)
        configure(scaleSlider, action: #selector(scaleChanged))
        configure(coefficientSlider, action: #selector(coefficientChanged))
        for label in [scaleValue, coefficientValue] {
            label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.alignment = .right
            label.setContentHuggingPriority(.required, for: .horizontal)
        }
        countPreview.font = NSFont.systemFont(ofSize: 12)
        countPreview.textColor = .secondaryLabelColor
        countPreview.preferredMaxLayoutWidth = 320

        let iconBlock = NSStackView(views: iconGrid())
        iconBlock.orientation = .vertical
        iconBlock.alignment = .leading
        iconBlock.spacing = 6
        watchStack.orientation = .vertical
        watchStack.alignment = .leading
        watchStack.spacing = 6

        let coffeeNote = NSTextField(labelWithString: "If memtree helps, buy me a coffee :)")
        coffeeNote.font = NSFont.systemFont(ofSize: 12)
        coffeeNote.textColor = .secondaryLabelColor
        coffeeNote.alignment = .center
        coffeeNote.translatesAutoresizingMaskIntoConstraints = false
        coffeeNote.widthAnchor.constraint(equalToConstant: 400).isActive = true

        let coffeeImage = ResourceLocator.main?.image(forResource: "bmc-button")
        let coffee: NSButton
        if let coffeeImage, coffeeImage.size.width > 0 {
            let coffeeWidth: CGFloat = 188
            coffeeImage.size = NSSize(
                width: coffeeWidth,
                height: coffeeWidth * coffeeImage.size.height / coffeeImage.size.width
            )
            coffee = NSButton(image: coffeeImage, target: self, action: #selector(openCoffee))
            coffee.imagePosition = .imageOnly
            coffee.imageScaling = .scaleProportionallyDown
            coffee.isBordered = false
        } else {
            coffee = NSButton(title: "Buy me a coffee", target: self, action: #selector(openCoffee))
            coffee.bezelStyle = .rounded
        }
        coffee.setAccessibilityLabel("Buy me a coffee")
        coffee.toolTip = "Buy me a coffee"
        let coffeeBlock = NSStackView(views: [coffeeNote, coffee])
        coffeeBlock.orientation = .vertical
        coffeeBlock.alignment = .centerX
        coffeeBlock.spacing = 12
        coffeeBlock.edgeInsets = NSEdgeInsets(top: 18, left: 0, bottom: 8, right: 0)

        let about = stack([
            aboutHeader(),
            row("Check", updateToggle),
            indented(note("Asks GitHub for the latest release. Nothing is downloaded or installed.")),
            row("Notify", notifyToggle),
            indented(notifyHint),
            coffeeBlock
        ])
        let general = stack([
            row("Show", displayControl),
            row("Refresh", intervalControl)
        ])
        let menu = stack([
            row("Icon", iconToggle),
            indented(iconBlock)
        ])
        let treemap = stack([
            row("Tiles", countControl),
            row("Dynamic", dynamicToggle),
            row("Factor", sliderRow(coefficientSlider, coefficientValue)),
            indented(countPreview),
            row("Area", sliderRow(scaleSlider, scaleValue), tip: TreemapSettingsTips.area),
            row("Shortcut", shortcutLine(), tip: TreemapSettingsTips.shortcut),
            row("Animation", animationToggle, tip: TreemapSettingsTips.animation),
            row("Palette", paletteControl),
            row("Colors", colorModeControl, tip: TreemapSettingsTips.colors),
            row("Watch", watchStack)
        ])
        trackPaletteTips()
        let built: [(NSToolbarItem.Identifier, NSStackView)] = [
            (.settingsAbout, about),
            (.settingsMenuBar, menu),
            (.settingsGeneral, general),
            (.settingsTreemap, treemap)
        ]
        var scrolls: [NSToolbarItem.Identifier: NSScrollView] = [:]
        for (identifier, page) in built {
            let scroll = scrollPage(page)
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.isHidden = identifier != currentTab
            content.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: content.topAnchor),
                scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
            scrolls[identifier] = scroll
            pageStacks[identifier] = page
        }
        setPages(scrolls)
        let toolbar = NSToolbar(identifier: "memtree.settings")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconAndLabel
        window?.toolbar = toolbar
        toolbar.selectedItemIdentifier = currentTab
        showNumbers()
        refreshIcons()
        refreshCountState()
        rebuildWatches()
        shortcutRecorder.onChange = { [weak self] combo in
            self?.onHotKey?(combo)
        }
        fitWindow()
    }

    private var storedPages: [NSToolbarItem.Identifier: NSScrollView] = [:]

    private func setPages(_ pages: [NSToolbarItem.Identifier: NSScrollView]) {
        storedPages = pages
    }

    private func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        return stack
    }

    private func scrollPage(_ stack: NSStackView) -> NSScrollView {
        SettingsPage.scroll(stack)
    }

    private func fitWindow() {
        guard let window, let stack = pageStacks[currentTab] else { return }
        let fitting = stack.fittingSize.height + 32
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        let limit = max(280, screen - 120)
        window.setContentSize(NSSize(width: 460, height: min(max(fitting, 240), limit)))
    }

    private func showPage(_ identifier: NSToolbarItem.Identifier) {
        tip.hide()
        currentTab = identifier
        window?.toolbar?.selectedItemIdentifier = identifier
        for (key, scroll) in storedPages {
            scroll.isHidden = key != identifier
        }
        fitWindow()
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case .settingsAbout:
            item.label = "About"
            item.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "About")
        case .settingsGeneral:
            item.label = "General"
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "General")
        case .settingsMenuBar:
            item.label = "Menu Bar"
            item.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Menu Bar")
        case .settingsTreemap:
            item.label = "Treemap"
            item.image = NSImage(systemSymbolName: "square.grid.3x3", accessibilityDescription: "Treemap")
        default:
            return nil
        }
        item.target = self
        item.action = #selector(tabChosen(_:))
        return item
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.settingsAbout, .settingsMenuBar, .settingsGeneral, .settingsTreemap]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    @objc private func tabChosen(_ sender: NSToolbarItem) {
        showPage(sender.itemIdentifier)
    }

    private func configure(_ slider: NSSlider, action: Selector) {
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = action
    }

    private func note(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = NSFont.systemFont(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 320
        return field
    }

    private func row(_ title: String, _ control: NSView, tip text: String? = nil) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 13)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 72).isActive = true
        if let text {
            // An underlined label explains its row in a tooltip that shows at once.
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .right
            label.attributedStringValue = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ])
            label.setAccessibilityHelp(text)
            let textWidth = ceil(label.attributedStringValue.size().width)
            tipTrackers.append(InstantTipTracker(view: label, tip: tip) { [weak label] point in
                guard let label else { return nil }
                return point.x >= label.bounds.width - textWidth - 2 ? text : nil
            })
        }
        let line = NSStackView(views: [label, control])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 12
        return line
    }

    private func aboutHeader() -> NSStackView {
        let icon = NSImageView(image: NSApp?.applicationIconImage ?? NSImage())
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 56).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 56).isActive = true
        let name = NSTextField(labelWithString: "memtree")
        name.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let version = NSTextField(labelWithString: SettingsAbout.versionLine())
        version.font = NSFont.systemFont(ofSize: 12)
        version.textColor = .secondaryLabelColor
        version.isSelectable = true
        let intro = NSTextField(wrappingLabelWithString: SettingsAbout.intro)
        intro.font = NSFont.systemFont(ofSize: 12)
        intro.preferredMaxLayoutWidth = 320
        let text = NSStackView(views: [name, version, intro])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        text.setCustomSpacing(8, after: version)
        let header = NSStackView(views: [icon, text])
        header.orientation = .horizontal
        header.alignment = .top
        header.spacing = 12
        header.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 10, right: 0)
        return header
    }

    private func trackPaletteTips() {
        let palettes = TreemapPalette.shipped
        tipTrackers.append(InstantTipTracker(view: paletteControl, tip: tip) { [weak paletteControl] point in
            guard let control = paletteControl, control.segmentCount > 0, control.bounds.width > 0 else { return nil }
            // Segments are filled equally, so the segment is the share of the width.
            let share = control.bounds.width / CGFloat(control.segmentCount)
            let index = min(max(Int(point.x / share), 0), control.segmentCount - 1)
            guard palettes.indices.contains(index) else { return nil }
            return TreemapPalette.summary(for: palettes[index].id)
        })
    }

    private func indented(_ view: NSView) -> NSStackView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let line = NSStackView(views: [spacer, view])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 12
        return line
    }

    private func shortcutLine() -> NSStackView {
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearHotKey))
        clear.bezelStyle = .rounded
        clear.controlSize = .small
        let line = NSStackView(views: [shortcutRecorder, clear])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 8
        return line
    }

    @objc private func clearHotKey() {
        shortcutRecorder.setCombo(nil)
        window?.makeFirstResponder(nil)
        onHotKey?(nil)
    }

    private func sliderRow(_ slider: NSSlider, _ value: NSTextField) -> NSStackView {
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        let line = NSStackView(views: [slider, value])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 8
        return line
    }

    private func iconGrid() -> [NSStackView] {
        let choices = MenuIcons.choices
        var rows: [NSStackView] = []
        for start in stride(from: 0, to: choices.count, by: 6) {
            let end = min(start + 6, choices.count)
            var buttons: [NSButton] = []
            for index in start..<end {
                let choice = choices[index]
                let button = NSButton()
                button.image = NSImage(systemSymbolName: choice.symbolName, accessibilityDescription: choice.label)
                button.imagePosition = .imageOnly
                button.bezelStyle = .texturedRounded
                button.controlSize = .small
                button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
                button.toolTip = choice.label
                button.tag = index
                button.target = self
                button.action = #selector(iconChosen(_:))
                button.setButtonType(.pushOnPushOff)
                button.translatesAutoresizingMaskIntoConstraints = false
                button.widthAnchor.constraint(equalToConstant: 36).isActive = true
                button.heightAnchor.constraint(equalToConstant: 26).isActive = true
                buttons.append(button)
                iconButtons.append(button)
            }
            let row = NSStackView(views: buttons)
            row.orientation = .horizontal
            row.spacing = 4
            rows.append(row)
        }
        return rows
    }

    private func refreshIcons() {
        let selected = MenuIcons.resolved(settings.menuIcon).id
        for button in iconButtons {
            let choice = MenuIcons.choices[button.tag]
            let on = settings.showMenuIcon && choice.id == selected
            button.state = on ? .on : .off
            button.isEnabled = settings.showMenuIcon
            button.contentTintColor = on ? .controlAccentColor : .secondaryLabelColor
        }
    }

    private func refreshCountState() {
        countControl.isEnabled = !settings.dynamicPageCount
        coefficientSlider.isEnabled = settings.dynamicPageCount
        coefficientValue.textColor = settings.dynamicPageCount ? .labelColor : .tertiaryLabelColor
        refreshCountPreview()
    }

    private func refreshCountPreview() {
        let factor = TreemapCount.clampedCoefficient(settings.pageCoefficient)
        if settings.dynamicPageCount, canvasArea > 0 {
            let count = TreemapCount.dynamicCount(area: canvasArea, coefficient: factor)
            countPreview.stringValue = "\(count) tiles in this window · √area × factor"
        } else if settings.dynamicPageCount {
            countPreview.stringValue = "Tile count is √area × factor when the window opens."
        } else {
            countPreview.stringValue = "Fixed \(settings.pageSize)"
        }
    }

    private func showNumbers() {
        // The Area slider and its number show the reversed control value, not the exponent.
        scaleValue.stringValue = String(format: "%.2f", scaleSlider.doubleValue)
        coefficientValue.stringValue = String(format: "%.2f", coefficientSlider.doubleValue)
        refreshCountPreview()
    }

    private func emit() {
        guard !applying else { return }
        onChange?(settings)
    }

    private func emitWatches() {
        guard !applying else { return }
        onWatches?(watches)
    }

    private func rebuildWatches() {
        watchStack.arrangedSubviews.forEach { view in
            watchStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if watches.isEmpty {
            watchStack.addArrangedSubview(note("No watched groups. Right-click a treemap tile."))
        }
        for (index, watch) in watches.enumerated() {
            let name = NSTextField(labelWithString: watch.name.isEmpty ? watch.id : watch.name)
            name.lineBreakMode = .byTruncatingTail
            name.toolTip = watch.id
            name.translatesAutoresizingMaskIntoConstraints = false
            name.widthAnchor.constraint(equalToConstant: 150).isActive = true
            let popup = NSPopUpButton()
            popup.controlSize = .small
            popup.font = NSFont.systemFont(ofSize: 12)
            popup.imagePosition = .imageLeft
            popup.imageScaling = .scaleNone
            popup.addItem(withTitle: "None")
            popup.lastItem?.representedObject = GroupWatchPreset.noneID
            popup.lastItem?.image = WatchColorDisc.image(for: GroupWatchPreset.noneID)
            for preset in GroupWatchPreset.all {
                popup.addItem(withTitle: preset.label)
                popup.lastItem?.representedObject = preset.id
                popup.lastItem?.image = WatchColorDisc.image(for: preset.id)
            }
            if let item = popup.itemArray.first(where: { ($0.representedObject as? String) == watch.color }) {
                popup.select(item)
            } else {
                popup.addItem(withTitle: GroupWatchPreset.label(for: watch.color))
                popup.lastItem?.representedObject = watch.color
                popup.lastItem?.image = WatchColorDisc.image(for: watch.color)
                popup.select(popup.lastItem)
            }
            popup.tag = index
            popup.target = self
            popup.action = #selector(watchColorChanged(_:))
            let delete = NSButton(title: "Delete", target: self, action: #selector(deleteWatch(_:)))
            delete.bezelStyle = .rounded
            delete.controlSize = .small
            delete.tag = index
            let line = NSStackView(views: [name, popup, delete])
            line.orientation = .horizontal
            line.alignment = .centerY
            line.spacing = 8
            watchStack.addArrangedSubview(line)
        }
        if watches.count >= GroupWatchList.limit {
            watchStack.addArrangedSubview(note(GroupWatchList.fullMessage))
        }
        if currentTab == .settingsTreemap {
            fitWindow()
        }
    }

    @objc private func displayChanged() {
        settings.showCPU = displayControl.selectedSegment == 1
        emit()
    }

    @objc private func intervalChanged() {
        let index = min(max(intervalControl.selectedSegment, 0), intervals.count - 1)
        settings.refreshSeconds = intervals[index]
        emit()
    }

    @objc private func countChanged() {
        let sizes = TreemapPaging.pageSizeChoices
        let index = min(max(countControl.selectedSegment, 0), sizes.count - 1)
        settings.pageSize = sizes[index]
        refreshCountPreview()
        emit()
    }

    @objc private func dynamicChanged() {
        settings.dynamicPageCount = dynamicToggle.state == .on
        refreshCountState()
        emit()
    }

    @objc private func paletteChanged() {
        let index = min(max(paletteControl.selectedSegment, 0), TreemapPalette.shipped.count - 1)
        settings.treemapPalette = TreemapPalette.shipped[index].id
        emit()
    }

    @objc private func colorModeChanged() {
        settings.treemapColorMode = colorModeControl.selectedSegment == 1
            ? TreemapColorMode.distinct.rawValue
            : TreemapColorMode.category.rawValue
        emit()
    }

    func setUpdateNotificationHint(_ text: String?) {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        notifyHint.stringValue = value
        notifyHint.isHidden = value.isEmpty
        if currentTab == .settingsAbout {
            fitWindow()
        }
    }

    @objc private func updateToggleChanged() {
        settings.checkForUpdates = updateToggle.state == .on
        emit()
    }

    @objc private func notifyToggleChanged() {
        settings.notifyWhenAvailable = notifyToggle.state == .on
        emit()
    }

    @objc private func animationToggleChanged() {
        settings.animateTreemap = animationToggle.state == .on
        emit()
    }

    @objc private func iconToggleChanged() {
        settings.showMenuIcon = iconToggle.state == .on
        refreshIcons()
        emit()
    }

    @objc private func iconChosen(_ sender: NSButton) {
        guard !applying, MenuIcons.choices.indices.contains(sender.tag) else { return }
        settings.menuIcon = MenuIcons.choices[sender.tag].id
        refreshIcons()
        emit()
    }

    @objc private func scaleChanged() {
        settings.areaExponent = TreemapScale.exponent(forControlValue: scaleSlider.doubleValue)
        showNumbers()
        emit()
    }

    @objc private func coefficientChanged() {
        let value = TreemapCount.clampedCoefficient(coefficientSlider.doubleValue)
        settings.pageCoefficient = value
        showNumbers()
        emit()
    }

    @objc private func watchColorChanged(_ sender: NSPopUpButton) {
        guard watches.indices.contains(sender.tag) else { return }
        let color = sender.selectedItem?.representedObject as? String ?? GroupWatchPreset.noneID
        let watch = watches[sender.tag]
        _ = GroupWatchList.upsert(&watches, id: watch.id, name: watch.name, color: color)
        rebuildWatches()
        emitWatches()
    }

    @objc private func deleteWatch(_ sender: NSButton) {
        guard watches.indices.contains(sender.tag) else { return }
        _ = GroupWatchList.remove(&watches, id: watches[sender.tag].id)
        rebuildWatches()
        emitWatches()
    }

    @objc private func openCoffee() {
        NSWorkspace.shared.open(SupportLink.url)
    }
}

private extension NSToolbarItem.Identifier {
    static let settingsAbout = NSToolbarItem.Identifier("about")
    static let settingsMenuBar = NSToolbarItem.Identifier("menuBar")
    static let settingsGeneral = NSToolbarItem.Identifier("general")
    static let settingsTreemap = NSToolbarItem.Identifier("treemap")
}
