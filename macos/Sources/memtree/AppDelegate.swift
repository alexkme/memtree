import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var pendingLinks: [URL] = []
    var openTreemapOnLaunch = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        TreemapShortcutMenu.install()
        menuBar = MenuBarController()
        menuBar?.start()
        if openTreemapOnLaunch {
            menuBar?.openTreemap()
        }
        let queued = pendingLinks
        pendingLinks.removeAll()
        for url in queued {
            menuBar?.open(url)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let menuBar else {
            pendingLinks.append(contentsOf: urls)
            return
        }
        for url in urls {
            menuBar.open(url)
        }
    }
}
