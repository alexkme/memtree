import XCTest
@testable import MemtreeCore

final class TreemapPointerCommandTests: XCTestCase {
    func testMouseBackAndForwardButtons() {
        XCTAssertEqual(TreemapPointerCommand.resolveMouseButton(3), .back)
        XCTAssertEqual(TreemapPointerCommand.resolveMouseButton(TreemapPointerCommand.backButton), .back)
        XCTAssertEqual(TreemapPointerCommand.resolveMouseButton(4), .forward)
        XCTAssertEqual(TreemapPointerCommand.resolveMouseButton(TreemapPointerCommand.forwardButton), .forward)
    }

    func testOtherMouseButtonsAreIgnored() {
        for button in [0, 1, 2, 5, -1] {
            XCTAssertNil(TreemapPointerCommand.resolveMouseButton(button), "button \(button)")
        }
    }

    func testSwipeRightGoesBackAndLeftGoesForward() {
        XCTAssertEqual(TreemapPointerCommand.resolveSwipe(deltaX: 1), .back)
        XCTAssertEqual(TreemapPointerCommand.resolveSwipe(deltaX: 0.1), .back)
        XCTAssertEqual(TreemapPointerCommand.resolveSwipe(deltaX: -1), .forward)
        XCTAssertEqual(TreemapPointerCommand.resolveSwipe(deltaX: -0.1), .forward)
        XCTAssertNil(TreemapPointerCommand.resolveSwipe(deltaX: 0))
    }

    func testGoBackThenForwardRestoresOffset() {
        var nav = TreemapNavState(offset: 40, pageSize: 20)
        XCTAssertTrue(nav.canGoBack)
        XCTAssertFalse(nav.canGoForward)
        XCTAssertTrue(nav.goBack())
        XCTAssertEqual(nav.offset, 20)
        XCTAssertTrue(nav.canGoForward)
        XCTAssertTrue(nav.goBack())
        XCTAssertEqual(nav.offset, 0)
        XCTAssertFalse(nav.canGoBack)
        XCTAssertTrue(nav.goForward())
        XCTAssertEqual(nav.offset, 20)
        XCTAssertTrue(nav.goForward())
        XCTAssertEqual(nav.offset, 40)
        XCTAssertFalse(nav.canGoForward)
        XCTAssertFalse(nav.goForward())
    }

    func testGoBackAtRootDoesNothing() {
        var nav = TreemapNavState()
        XCTAssertFalse(nav.goBack())
        XCTAssertEqual(nav.offset, 0)
        XCTAssertEqual(nav.forwardOffsets, [])
    }

    func testDrillClearsForwardStack() {
        var nav = TreemapNavState(offset: 40, pageSize: 20)
        nav.goBack()
        XCTAssertTrue(nav.canGoForward)
        nav.drill()
        XCTAssertEqual(nav.offset, 40)
        XCTAssertFalse(nav.canGoForward)
    }

    func testCrumbJumpRemembersForward() {
        var nav = TreemapNavState(offset: 40, pageSize: 20)
        nav.jump(to: 0)
        XCTAssertEqual(nav.offset, 0)
        XCTAssertEqual(nav.forwardOffsets, [40])
        XCTAssertTrue(nav.goForward())
        XCTAssertEqual(nav.offset, 40)
    }

    func testSearchJumpClearsForward() {
        var nav = TreemapNavState(offset: 40, pageSize: 20)
        nav.goBack()
        nav.jump(to: 20, rememberForward: false)
        XCTAssertEqual(nav.offset, 20)
        XCTAssertFalse(nav.canGoForward)
    }

    func testResetAndResizeClearForward() {
        var nav = TreemapNavState(offset: 40, pageSize: 20)
        nav.goBack()
        nav.reset(pageSize: 40)
        XCTAssertEqual(nav.offset, 0)
        XCTAssertEqual(nav.pageSize, 40)
        XCTAssertFalse(nav.canGoForward)

        nav = TreemapNavState(offset: 40, pageSize: 20)
        nav.goBack()
        nav.resizePage(to: 40)
        XCTAssertEqual(nav.offset, 0)
        XCTAssertEqual(nav.pageSize, 40)
        XCTAssertFalse(nav.canGoForward)
    }

    func testRetreatFromEmptyDoesNotRecordForward() {
        var nav = TreemapNavState(offset: 40, pageSize: 20)
        nav.retreatFromEmpty()
        XCTAssertEqual(nav.offset, 20)
        XCTAssertFalse(nav.canGoForward)
    }
}

final class TreemapTileClickTests: XCTestCase {
    func testSingleClickOnlySelects() {
        XCTAssertEqual(TreemapTileClick.resolve(clickCount: 1, isOther: false), .select)
        XCTAssertEqual(TreemapTileClick.resolve(clickCount: 1, isOther: true), .select)
    }

    func testDoubleClickOpens() {
        XCTAssertEqual(TreemapTileClick.resolve(clickCount: 2, isOther: false), .openGroup)
        XCTAssertEqual(TreemapTileClick.resolve(clickCount: 2, isOther: true), .drillOther)
    }

    func testTripleClickDoesNotDrillAgain() {
        XCTAssertNil(TreemapTileClick.resolve(clickCount: 3, isOther: true))
        XCTAssertNil(TreemapTileClick.resolve(clickCount: 3, isOther: false))
    }
}
