import XCTest
@testable import MemtreeCore

final class TreemapMenuTests: XCTestCase {
    func testAbsentWindowOpens() {
        XCTAssertEqual(TreemapMenu.action(for: .absent), .open)
    }

    func testFrontWindowOnTheActiveDesktopCloses() {
        XCTAssertEqual(TreemapMenu.action(for: .frontOnActiveSpace), .close)
    }

    func testWindowOnAnotherDesktopMovesHere() {
        XCTAssertEqual(TreemapMenu.action(for: .notFront), .moveToActiveSpace)
    }

    func testFullScreenWindowIsRevealedInsteadOfClosed() {
        XCTAssertEqual(TreemapMenu.action(for: .fullScreen), .revealFullScreen)
    }

    func testProcessListCreatesOneWindowThenBringsItForward() {
        XCTAssertEqual(ProcessListWindowPolicy.resolve(isOpen: false), .create)
        XCTAssertEqual(ProcessListWindowPolicy.resolve(isOpen: true), .bringForward)
    }
}
