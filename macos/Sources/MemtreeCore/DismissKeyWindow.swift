import AppKit

/// Process info and sample report window. Esc and ⌘W close it before a focused
/// text view can consume the event.
///
/// A text view turns Esc into `cancelOperation:` inside `keyDown`, so the window
/// never sees that call when the text view is first responder. A Korean input
/// source can also report a character other than Escape for key code 0x35.
/// `sendEvent` runs first and matches the hardware key. ⌘W is a key equivalent,
/// so it is handled in `performKeyEquivalent` before the text view or the menu.
/// A sheet, such as the quit confirmation, keeps the key so it can cancel itself.
///
/// The window opens with no control focused. AppKit would otherwise make the
/// first button — the parent-process link — first responder and draw its ring.
/// An invisible anchor holds the focus until the user clicks or types.
public final class DismissKeyWindow: NSWindow {
    private let focusAnchor = FocusAnchor()
    private var acceptsControlFocus = false

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
            acceptsControlFocus = true
        }
        if attachedSheet == nil, event.type == .keyDown, closes(event) == .escape {
            performClose(nil)
            return
        }
        if event.type == .keyDown {
            acceptsControlFocus = true
        }
        super.sendEvent(event)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, closes(event) == .commandW {
            performClose(nil)
            return true
        }
        // The hidden Edit menu also binds these keys. Handling them here covers
        // the field editor when the menu has not been installed yet.
        if attachedSheet == nil, let edit = textEdit(event), send(edit) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func makeKeyAndOrderFront(_ sender: Any?) {
        prepareInitialFocus()
        super.makeKeyAndOrderFront(sender)
        applyInitialFocus()
    }

    public override func orderFrontRegardless() {
        prepareInitialFocus()
        super.orderFrontRegardless()
        applyInitialFocus()
    }

    public override func becomeKey() {
        super.becomeKey()
        applyInitialFocus()
    }

    public override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if !acceptsControlFocus, shouldHoldFocus(insteadOf: responder) {
            prepareInitialFocus()
            return super.makeFirstResponder(focusAnchor)
        }
        return super.makeFirstResponder(responder)
    }

    private func prepareInitialFocus() {
        guard let content = contentView else { return }
        if focusAnchor.superview !== content {
            focusAnchor.removeFromSuperview()
            content.addSubview(focusAnchor, positioned: .below, relativeTo: nil)
        }
        initialFirstResponder = focusAnchor
    }

    private func applyInitialFocus() {
        guard !acceptsControlFocus else { return }
        prepareInitialFocus()
        _ = super.makeFirstResponder(focusAnchor)
    }

    private func shouldHoldFocus(insteadOf responder: NSResponder?) -> Bool {
        guard let responder, responder !== self, responder !== focusAnchor else { return false }
        return true
    }

    private func textEdit(_ event: NSEvent) -> TextEditCommand? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return TextEditCommand.resolve(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            command: flags.contains(.command),
            option: flags.contains(.option),
            control: flags.contains(.control),
            shift: flags.contains(.shift)
        )
    }

    private func send(_ command: TextEditCommand) -> Bool {
        let selector: Selector
        switch command {
        case .copy:
            selector = #selector(NSText.copy(_:))
        case .selectAll:
            selector = #selector(NSText.selectAll(_:))
        }
        return NSApp.sendAction(selector, to: nil, from: self)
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
}

/// Holds keyboard focus without drawing a ring or receiving clicks.
/// Tab still moves to the next control; the anchor itself stays out of the loop.
private final class FocusAnchor: NSView {
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(sender)
    }
}
