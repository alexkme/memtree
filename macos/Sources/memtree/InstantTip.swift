import AppKit

/// A tooltip that appears as soon as the pointer is over a hot spot, without the
/// system tooltip delay. One tip window is shared by every tracker in a window.
@MainActor
final class InstantTip {
    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private weak var owner: NSWindow?

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 24),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let box = TipBackground()
        label.font = NSFont.toolTipsFont(ofSize: 0)
        label.textColor = .labelColor
        label.preferredMaxLayoutWidth = 280
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7)
        ])
        panel.contentView = box
    }

    func show(_ text: String, in window: NSWindow?) {
        guard let window, !text.isEmpty else {
            hide()
            return
        }
        panel.appearance = window.effectiveAppearance
        if label.stringValue != text {
            label.stringValue = text
        }
        let size = panel.contentView?.fittingSize ?? NSSize(width: 120, height: 24)
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x + 10, y: mouse.y - 22 - size.height)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            if origin.y < visible.minY + 4 {
                origin.y = mouse.y + 16
            }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if owner !== window {
            owner?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
            owner = window
        }
        panel.orderFront(nil)
    }

    func hide() {
        guard panel.isVisible else { return }
        owner?.removeChildWindow(panel)
        owner = nil
        panel.orderOut(nil)
    }
}

/// Watches one view and shows `text(point)` in the shared tip while the pointer is
/// over it. The text closure gets the point in the view's coordinates and returns
/// nil where there is no tip, so one view can have several hot spots.
@MainActor
final class InstantTipTracker: NSResponder {
    private weak var view: NSView?
    private let tip: InstantTip
    private let text: (NSPoint) -> String?
    private var shown: String?

    init(view: NSView, tip: InstantTip, text: @escaping (NSPoint) -> String?) {
        self.view = view
        self.tip = tip
        self.text = text
        super.init()
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        view.addTrackingArea(area)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func mouseEntered(with event: NSEvent) {
        update(event)
    }

    override func mouseMoved(with event: NSEvent) {
        update(event)
    }

    override func mouseExited(with event: NSEvent) {
        shown = nil
        tip.hide()
    }

    private func update(_ event: NSEvent) {
        guard let view, view.window != nil, !view.isHiddenOrHasHiddenAncestor else {
            if shown != nil {
                shown = nil
                tip.hide()
            }
            return
        }
        let point = view.convert(event.locationInWindow, from: nil)
        let value = text(point)
        guard let value, !value.isEmpty else {
            if shown != nil {
                shown = nil
                tip.hide()
            }
            return
        }
        if value != shown {
            shown = value
            tip.show(value, in: view.window)
        }
    }
}

/// Rounded tooltip background drawn with system colors, so it follows light and dark mode.
private final class TipBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
