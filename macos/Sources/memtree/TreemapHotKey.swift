import AppKit
import Carbon
import MemtreeCore

/// A system-wide shortcut that opens or closes the treemap the same way a menu bar click does.
/// There is no default. Passing nil turns it off.
@MainActor
final class TreemapHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: (() -> Void)?

    func update(_ combo: HotKeyCombo?) {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        guard let combo, !combo.modifiers.isEmpty else { return }
        installHandler()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode),
            carbon(combo.modifiers),
            EventHotKeyID(signature: 0x4D545245, id: 1),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKey = ref
        }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let user = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
            guard let user else { return noErr }
            Unmanaged<TreemapHotKey>.fromOpaque(user).takeUnretainedValue().onPress?()
            return noErr
        }, 1, &spec, user, &handler)
    }

    private func carbon(_ modifiers: HotKeyModifiers) -> UInt32 {
        var value: UInt32 = 0
        if modifiers.contains(.command) { value |= UInt32(cmdKey) }
        if modifiers.contains(.option) { value |= UInt32(optionKey) }
        if modifiers.contains(.control) { value |= UInt32(controlKey) }
        if modifiers.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }
}
