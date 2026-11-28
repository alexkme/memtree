import Foundation

/// Keyboard commands used by the treemap window.
///
/// Matching is based on hardware key codes so Cmd+F still works when a
/// non-Latin input source changes `charactersIgnoringModifiers`.
public enum TreemapKeyCommand: Equatable, Sendable {
    case find
    case settings
    case cancel

    public static let ansiF: UInt16 = 0x03
    public static let ansiComma: UInt16 = 0x2B
    public static let escape: UInt16 = 0x35

    public static func resolve(
        keyCode: UInt16,
        characters: String?,
        command: Bool,
        option: Bool,
        control: Bool,
        shift: Bool
    ) -> TreemapKeyCommand? {
        if keyCode == escape {
            if command || option || control { return nil }
            return .cancel
        }
        let commandOnly = command && !option && !control && !shift
        guard commandOnly else { return nil }
        let key = characters?.lowercased()
        if keyCode == ansiF || key == "f" {
            return .find
        }
        if keyCode == ansiComma || key == "," {
            return .settings
        }
        return nil
    }
}

/// What Esc closes in the treemap: search first, then the process list.
public enum TreemapEscapeAction: Equatable, Sendable {
    case closeSearch
    case closeProcessList

    public static func resolve(searchOpen: Bool, processListOpen: Bool) -> TreemapEscapeAction? {
        if searchOpen { return .closeSearch }
        if processListOpen { return .closeProcessList }
        return nil
    }
}

/// Esc in the process list. An open context menu is closed by itself.
public enum ProcessListEscapeAction: Equatable, Sendable {
    case closeMenu
    case closeFilter
    case closeWindow

    public static func resolve(contextMenuOpen: Bool, filterOpen: Bool) -> ProcessListEscapeAction {
        if contextMenuOpen { return .closeMenu }
        if filterOpen { return .closeFilter }
        return .closeWindow
    }
}
