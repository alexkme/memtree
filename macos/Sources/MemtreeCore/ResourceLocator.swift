import Foundation

/// Finds the SwiftPM resource bundle of the executable target without ever trapping.
///
/// The accessor SwiftPM generates (`Bundle.module`) only looks next to `Bundle.main.bundleURL`
/// (the `.app` root) and at the absolute build path, and it traps when both miss. The app
/// ships the bundle in `Contents/Resources`, so installs without a build folder (Homebrew,
/// the zip download) must not use it. This lookup tries the right places and returns nil
/// when the bundle is missing, so callers can fall back.
public enum ResourceLocator {
    public static let bundleName = "memtree_memtree.bundle"

    /// Places to look, best first: the app's Resources, then next to the executable
    /// (`swift run`, a bare binary), then the main bundle root.
    public static func candidates(resourceURL: URL?, executableURL: URL?, bundleURL: URL) -> [URL] {
        var urls: [URL] = []
        if let resourceURL {
            urls.append(resourceURL.appendingPathComponent(bundleName, isDirectory: true))
        }
        if let executableURL {
            urls.append(
                executableURL.resolvingSymlinksInPath()
                    .deletingLastPathComponent()
                    .appendingPathComponent(bundleName, isDirectory: true)
            )
        }
        urls.append(bundleURL.appendingPathComponent(bundleName, isDirectory: true))
        return urls
    }

    public static func find(
        resourceURL: URL?,
        executableURL: URL?,
        bundleURL: URL,
        fileManager: FileManager = .default
    ) -> Bundle? {
        for url in candidates(resourceURL: resourceURL, executableURL: executableURL, bundleURL: bundleURL) {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
               let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return nil
    }

    /// The resource bundle for the running process, or nil when it can't be found.
    public static let main: Bundle? = find(
        resourceURL: Bundle.main.resourceURL,
        executableURL: Bundle.main.executableURL,
        bundleURL: Bundle.main.bundleURL
    )
}
