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
public final class DismissKeyWindow: NSWindow {
    public override func sendEvent(_ event: NSEvent) {
        if attachedSheet == nil, event.type == .keyDown, closes(event) == .escape {
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, closes(event) == .commandW {
            performClose(nil)
            return true
        }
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
}
