import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    var openTreemapOnLaunch = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        TreemapShortcutMenu.install()
        menuBar = MenuBarController()
        menuBar?.start()
        if openTreemapOnLaunch {
            menuBar?.openTreemap()
        }
    }
}
