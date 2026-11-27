import AppKit

@MainActor
enum WindowFront {
    /// Brings a window above other apps' windows. memtree is an accessory app, so it is
    /// not frontmost when the user clicks its menu bar item; activation alone can leave
    /// the window behind. This also covers a window that is already open or minimized.
    static func bring(_ window: NSWindow?) {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
