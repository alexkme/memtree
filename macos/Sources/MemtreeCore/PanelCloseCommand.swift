import Foundation

/// Keys that close the process info window and the sample report window.
///
/// The treemap window does not use this. It still closes search first, then the
/// process list.
///
/// Escape is the hardware key so a Korean input source still matches when the
/// reported character is not Escape. Command-W uses the same key-code match,
/// with a Latin character fallback when the key code is unavailable.
public enum PanelCloseCommand: Equatable, Sendable {
    case escape
    case commandW

    public static let escapeKeyCode: UInt16 = 0x35
    public static let ansiW: UInt16 = 0x0D

    public static func resolve(
        keyCode: UInt16,
        characters: String?,
        command: Bool,
        option: Bool,
        control: Bool,
        shift: Bool
    ) -> PanelCloseCommand? {
        if keyCode == escapeKeyCode {
            if command || option || control { return nil }
            return .escape
        }
        let commandOnly = command && !option && !control && !shift
        guard commandOnly else { return nil }
        let key = characters?.lowercased()
        if keyCode == ansiW || key == "w" {
            return .commandW
        }
        return nil
    }
}
