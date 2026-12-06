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

    func testTreemapRefreshIsFourSecondsUnlessBurstIsOnAndVisible() {
        XCTAssertEqual(BurstRefresh.idleInterval, 4)
        XCTAssertEqual(
            BurstRefresh.refreshInterval(paused: false, burstEnabled: false, windowVisible: true),
            4
        )
        XCTAssertEqual(
            BurstRefresh.refreshInterval(paused: false, burstEnabled: false, windowVisible: false),
            4
        )
        XCTAssertEqual(
            BurstRefresh.refreshInterval(paused: false, burstEnabled: true, windowVisible: true),
            1
        )
        XCTAssertNil(BurstRefresh.refreshInterval(paused: false, burstEnabled: true, windowVisible: false))
        XCTAssertNil(BurstRefresh.refreshInterval(paused: true, burstEnabled: true, windowVisible: true))
        XCTAssertNil(BurstRefresh.refreshInterval(paused: true, burstEnabled: false, windowVisible: true))
        XCTAssertFalse(BurstRefresh.reusesSnapshotForHistory(paused: true))
        XCTAssertTrue(BurstRefresh.reusesSnapshotForHistory(paused: false))
    }

    func testPauseStampIsTheLocalClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(PauseStamp.text(Date(timeIntervalSince1970: 3_661), calendar: calendar), "01:01:01")
        XCTAssertEqual(PauseStamp.text(Date(timeIntervalSince1970: 86_347), calendar: calendar), "23:59:07")
    }
}
