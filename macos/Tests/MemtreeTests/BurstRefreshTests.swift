import XCTest
@testable import MemtreeCore

final class BurstRefreshTests: XCTestCase {
    func testBurstSamplesOnlyWhileEnabledAndVisible() {
        XCTAssertEqual(BurstRefresh.interval, 1)
        XCTAssertFalse(BurstRefresh.recordsHistory)
        XCTAssertTrue(BurstRefresh.isSampling(enabled: true, windowVisible: true))
        XCTAssertFalse(BurstRefresh.isSampling(enabled: true, windowVisible: false))
        XCTAssertFalse(BurstRefresh.isSampling(enabled: false, windowVisible: true))
        XCTAssertFalse(BurstRefresh.isSampling(enabled: false, windowVisible: false))
    }
}
