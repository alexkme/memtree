import Foundation

/// Copy and Select All for the process info window.
///
/// A menu bar app has no Edit menu unless one is installed, so AppKit never
/// delivers ⌘C or ⌘A to a selected text field. Matching uses the hardware key
/// code so a Korean input source still copies when the reported character is
/// not "c" or "a".
public enum TextEditCommand: Equatable, Sendable {
    case copy
    case selectAll

    public static let ansiC: UInt16 = 0x08
    public static let ansiA: UInt16 = 0x00

    public static func resolve(
        keyCode: UInt16,
        characters: String?,
        command: Bool,
        option: Bool,
        control: Bool,
        shift: Bool
    ) -> TextEditCommand? {
        let commandOnly = command && !option && !control && !shift
        guard commandOnly else { return nil }
        let key = characters?.lowercased()
        if keyCode == ansiC || key == "c" {
            return .copy
        }
        if keyCode == ansiA || key == "a" {
            return .selectAll
        }
        return nil
    }
}
