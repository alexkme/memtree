import AppKit
import MemtreeCore

/// Click, then press a shortcut. Delete clears it. A modifier is required so a bare letter
/// is not swallowed everywhere.
@MainActor
final class ShortcutRecorder: NSControl {
    var onChange: ((HotKeyCombo?) -> Void)?
    private var combo: HotKeyCombo?
    private var recording = false
    private static let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setCombo(_ combo: HotKeyCombo?) {
        self.combo = combo
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        recording = true
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let code = event.keyCode
        if code == 51 || code == 117 {
            setCombo(nil)
            onChange?(nil)
            return
        }
        if code == 53 {
            window?.makeFirstResponder(nil)
            return
        }
        if Self.modifierKeyCodes.contains(code) { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers = HotKeyModifiers()
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        guard !modifiers.isEmpty else { return }
        let next = HotKeyCombo(keyCode: code, modifiers: modifiers)
        setCombo(next)
        onChange?(next)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 168, height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        let text = recording ? (combo?.display ?? "Type a shortcut") : (combo?.display ?? "None")
        let bounds = self.bounds
        NSColor.controlBackgroundColor.setFill()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        path.fill()
        (recording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = recording ? 2 : 1
        path.stroke()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: combo == nil && !recording ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let string = text as NSString
        let size = string.size(withAttributes: attributes)
        string.draw(
            in: NSRect(x: 4, y: (bounds.height - size.height) / 2, width: bounds.width - 8, height: size.height),
            withAttributes: attributes
        )
    }
}
