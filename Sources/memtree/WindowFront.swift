import AppKit
import MemtreeCore

@MainActor
enum WindowFront {
    /// Brings a window above other apps' windows. memtree is an accessory app, so it is
    /// not frontmost when the user clicks its menu bar item; activation alone can leave
    /// the window behind. This also covers a window that is already open or minimized.
    ///
    /// `moveToActiveSpace` pulls a normal window onto the desktop the user is on.
    /// A fullscreen window must not move; activating it switches to its own desktop,
    /// including one on another display.
    static func bring(_ window: NSWindow?, moveToActiveSpace: Bool = false) {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        let fullscreen = window.styleMask.contains(.fullScreen)
        if fullscreen || !moveToActiveSpace {
            window.collectionBehavior.remove(.moveToActiveSpace)
        } else {
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.collectionBehavior.insert(.fullScreenPrimary)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

@MainActor
enum TreemapWindowProbe {
    static func visibility(of window: NSWindow?) -> TreemapVisibility {
        guard let window else { return .absent }
        if window.styleMask.contains(.fullScreen) { return .fullScreen }
        let onScreen = window.isVisible && !window.isMiniaturized
        guard onScreen || window.isMiniaturized else { return .absent }
        if onScreen, isOnActiveSpace(window), isFrontmost(window) {
            return .frontOnActiveSpace
        }
        return .notFront
    }

    private static func isOnActiveSpace(_ window: NSWindow) -> Bool {
        onScreenWindowNumbers().contains(window.windowNumber)
    }

    private static func isFrontmost(_ window: NSWindow) -> Bool {
        frontmostWindowNumber() == window.windowNumber
    }

    private static func onScreenWindowNumbers() -> Set<Int> {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var numbers = Set<Int>()
        for entry in info {
            if let number = entry[kCGWindowNumber as String] as? Int {
                numbers.insert(number)
            }
        }
        return numbers
    }

    /// The frontmost normal window. Menu-bar and panel layers are skipped.
    private static func frontmostWindowNumber() -> Int? {
        guard let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }
        for entry in info {
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            if layer != 0 { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            if alpha <= 0 { continue }
            let bounds = entry[kCGWindowBounds as String] as? [String: Any]
            let width = (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0
            if width < 2 || height < 2 { continue }
            return entry[kCGWindowNumber as String] as? Int
        }
        return nil
    }
}
