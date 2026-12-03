import AppKit
import MemtreeCore

@MainActor
final class SettingsWindowController: NSWindowController {
    var onChange: ((AppSettings) -> Void)?
    var onHotKey: ((HotKeyCombo?) -> Void)?

    private var settings = AppSettings.default
    private var applying = false
    private var canvasArea: Double = 0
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
    private let iconToggle = NSButton(checkboxWithTitle: "Show", target: nil, action: nil)
    private let dynamicToggle = NSButton(checkboxWithTitle: "Fit to window", target: nil, action: nil)
    private let updateToggle = NSButton(checkboxWithTitle: "Once a day", target: nil, action: nil)
    private let notifyToggle = NSButton(checkboxWithTitle: "Notify when available", target: nil, action: nil)
    private let notifyHint = NSTextField(wrappingLabelWithString: "")
    private let animationToggle = NSButton(checkboxWithTitle: "On", target: nil, action: nil)
    private var formStack: NSStackView?
    private var iconButtons: [NSButton] = []
    private let scaleSlider = NSSlider(
        value: TreemapScale.exponent,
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
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        self.init(window: window)
        build()
    }

    func show(_ settings: AppSettings, hotKey: HotKeyCombo?, canvasArea: Double, near parent: NSWindow?) {
        applying = true
        self.settings = settings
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
        scaleSlider.doubleValue = TreemapScale.clamped(settings.areaExponent)
        coefficientSlider.doubleValue = TreemapCount.clampedCoefficient(settings.pageCoefficient)
        shortcutRecorder.setCombo(hotKey)
        showNumbers()
        refreshIcons()
        refreshCountState()
        applying = false
        present(near: parent)
    }

    func setCanvasArea(_ area: Double) {
        canvasArea = area
        refreshCountPreview()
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
        let indentedIcons = indented(iconBlock)

        let coffeeNote = NSTextField(labelWithString: "If memtree helps, buy me a coffee :)")
        coffeeNote.font = NSFont.systemFont(ofSize: 12)
        coffeeNote.textColor = .secondaryLabelColor
        coffeeNote.alignment = .center
        coffeeNote.translatesAutoresizingMaskIntoConstraints = false
        coffeeNote.widthAnchor.constraint(equalToConstant: 420).isActive = true

        // Never use Bundle.module here: it traps when the bundle is not at the build path.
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
        coffeeBlock.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 8, right: 0)

        let stack = NSStackView(views: [
            heading("Menu Bar"),
            row("Show", displayControl),
            row("Refresh", intervalControl),
            row("Icon", iconToggle),
            indentedIcons,
            separator(),
            heading("Treemap"),
            row("Tiles", countControl),
            row("Dynamic", dynamicToggle),
            row("Factor", sliderRow(coefficientSlider, coefficientValue)),
            indented(countPreview),
            row("Area", sliderRow(scaleSlider, scaleValue)),
            indented(note("Shown sizes and percents stay the same. Lower values shrink large tiles and grow small ones.")),
            row("Shortcut", shortcutLine()),
            indented(note("Opens the treemap, like a menu bar click. No shortcut until you set one. Delete or Clear turns it off.")),
            row("Animation", animationToggle),
            indented(note("A quarter-second move when drilling, going back, or refreshing. Off when Reduce Motion is on. Switching Memory and CPU does not move.")),
            separator(),
            heading("Updates"),
            row("Check", updateToggle),
            indented(note("Asks GitHub for the latest release. Nothing is downloaded or installed.")),
            row("Notify", notifyToggle),
            indented(notifyHint),
            separator(),
            coffeeBlock
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        formStack = stack
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])
        let height = stack.fittingSize.height + 36
        window?.setContentSize(NSSize(width: 460, height: max(height, 520)))
        showNumbers()
        refreshIcons()
        refreshCountState()
        shortcutRecorder.onChange = { [weak self] combo in
            self?.onHotKey?(combo)
        }
    }

    private func configure(_ slider: NSSlider, action: Selector) {
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = action
    }

    private func heading(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        return field
    }

    private func note(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = NSFont.systemFont(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 320
        return field
    }

    private func row(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 13)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let line = NSStackView(views: [label, control])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 12
        return line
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

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 420).isActive = true
        return box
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
        scaleValue.stringValue = String(format: "%.2f", scaleSlider.doubleValue)
        coefficientValue.stringValue = String(format: "%.2f", coefficientSlider.doubleValue)
        refreshCountPreview()
    }

    private func emit() {
        guard !applying else { return }
        onChange?(settings)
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

    func setUpdateNotificationHint(_ text: String?) {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        notifyHint.stringValue = value
        notifyHint.isHidden = value.isEmpty
        guard let window, let stack = formStack else { return }
        let height = stack.fittingSize.height + 36
        window.setContentSize(NSSize(width: 460, height: max(height, 520)))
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
        let value = TreemapScale.clamped(scaleSlider.doubleValue)
        settings.areaExponent = value
        showNumbers()
        emit()
    }

    @objc private func coefficientChanged() {
        let value = TreemapCount.clampedCoefficient(coefficientSlider.doubleValue)
        settings.pageCoefficient = value
        showNumbers()
        emit()
    }

    @objc private func openCoffee() {
        NSWorkspace.shared.open(SupportLink.url)
    }
}
