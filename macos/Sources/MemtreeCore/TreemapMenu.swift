import Foundation

/// Where the treemap window is, from the menu bar's point of view.
public enum TreemapVisibility: Equatable, Sendable {
    case absent
    case fullScreen
    /// Visible on the active desktop and already the front window.
    case frontOnActiveSpace
    /// Open, but behind another window, miniaturized, or on another desktop.
    case notFront
}

public enum TreemapMenuAction: Equatable, Sendable {
    case open
    case close
    /// Move a normal window onto the active desktop and bring it forward.
    case moveToActiveSpace
    /// Switch to the desktop that already shows the fullscreen window.
    case revealFullScreen
}

/// The process list is one window for the whole app.
public enum ProcessListOpen: Equatable, Sendable {
    case create
    case bringForward
}

public enum ProcessListWindowPolicy {
    public static func resolve(isOpen: Bool) -> ProcessListOpen {
        isOpen ? .bringForward : .create
    }
}

public enum TreemapMenu {
    /// A normal window that is already in front toggles closed.
    /// A fullscreen window never toggles; the click goes to its desktop instead,
    /// including a fullscreen window on another display.
    public static func action(for visibility: TreemapVisibility) -> TreemapMenuAction {
        switch visibility {
        case .absent:
            return .open
        case .frontOnActiveSpace:
            return .close
        case .notFront:
            return .moveToActiveSpace
        case .fullScreen:
            return .revealFullScreen
        }
    }
}
