import XCTest
@testable import MemtreeCore

final class ResourceLocatorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("memtree-resources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeBundle(at directory: URL) throws {
        let bundle = directory.appendingPathComponent(ResourceLocator.bundleName, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    }

    private func app() throws -> (bundleURL: URL, resources: URL, executable: URL) {
        let appURL = root.appendingPathComponent("Memtree.app", isDirectory: true)
        let resources = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let macOS = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        return (appURL, resources, macOS.appendingPathComponent("memtree"))
    }

    func testFindsBundleInAppResources() throws {
        let layout = try app()
        try makeBundle(at: layout.resources)
        let found = ResourceLocator.find(
            resourceURL: layout.resources, executableURL: layout.executable, bundleURL: layout.bundleURL
        )
        XCTAssertNotNil(found)
        XCTAssertTrue(found!.bundleURL.path.hasSuffix("Contents/Resources/" + ResourceLocator.bundleName))
    }

    func testMissingBundleReturnsNilInsteadOfTrapping() throws {
        let layout = try app()
        let found = ResourceLocator.find(
            resourceURL: layout.resources, executableURL: layout.executable, bundleURL: layout.bundleURL
        )
        XCTAssertNil(found)
    }

    func testFindsBundleNextToBareExecutable() throws {
        let build = root.appendingPathComponent("build", isDirectory: true)
        try makeBundle(at: build)
        let found = ResourceLocator.find(
            resourceURL: nil,
            executableURL: build.appendingPathComponent("memtree"),
            bundleURL: build
        )
        XCTAssertNotNil(found)
    }

    func testFollowsExecutableSymlink() throws {
        let layout = try app()
        try makeBundle(at: layout.resources)
        let realExecutable = layout.executable
        FileManager.default.createFile(atPath: realExecutable.path, contents: Data())
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let link = bin.appendingPathComponent("memtree")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realExecutable)
        let found = ResourceLocator.find(resourceURL: nil, executableURL: link, bundleURL: bin)
        XCTAssertNil(found, "the bundle is in Resources, not beside the executable")
        let beside = layout.executable.deletingLastPathComponent()
        try makeBundle(at: beside)
        XCTAssertNotNil(ResourceLocator.find(resourceURL: nil, executableURL: link, bundleURL: bin))
    }

    func testCandidateOrderPrefersResources() throws {
        let layout = try app()
        let urls = ResourceLocator.candidates(
            resourceURL: layout.resources, executableURL: layout.executable, bundleURL: layout.bundleURL
        )
        XCTAssertEqual(urls.first?.deletingLastPathComponent().lastPathComponent, "Resources")
        XCTAssertEqual(urls.count, 3)
    }
}
