import XCTest
@testable import MemtreeCore

final class ProcessListVacancyTests: XCTestCase {
    func testNoProcessesShowsNoticeAndClosesAfterThreeSeconds() {
        XCTAssertEqual(
            ProcessListVacancy.resolve(remaining: 0, filterActive: false),
            .showNotice(closeAfter: 3)
        )
        XCTAssertEqual(ProcessListVacancy.closeDelay, 3)

        var schedule = ProcessListCloseSchedule.idle
        XCTAssertEqual(schedule.handle(.showNotice(closeAfter: 3)), .arm(after: 3))
        XCTAssertEqual(schedule.handle(.showNotice(closeAfter: 3)), .none)
        XCTAssertEqual(schedule.delayElapsed(), .close)
        XCTAssertFalse(schedule.armed)
    }

    func testProcessesComingBackCancelTheClose() {
        var schedule = ProcessListCloseSchedule.idle
        XCTAssertEqual(
            schedule.handle(ProcessListVacancy.resolve(remaining: 0, filterActive: false)),
            .arm(after: 3)
        )
        XCTAssertEqual(
            ProcessListVacancy.resolve(remaining: 2, filterActive: false),
            .showList
        )
        XCTAssertEqual(schedule.handle(.showList), .cancel)
        XCTAssertEqual(schedule.delayElapsed(), .none)
        XCTAssertFalse(schedule.armed)
    }

    func testSearchFilterWithNoMatchesDoesNotClose() {
        XCTAssertEqual(ProcessListVacancy.resolve(remaining: 4, filterActive: true), .showList)
        XCTAssertEqual(ProcessListVacancy.resolve(remaining: 0, filterActive: true), .showList)

        var schedule = ProcessListCloseSchedule.idle
        XCTAssertEqual(schedule.handle(.showList), .none)
        XCTAssertFalse(schedule.armed)

        _ = schedule.handle(.showNotice(closeAfter: 3))
        XCTAssertEqual(schedule.handle(.showList), .cancel)
        XCTAssertEqual(schedule.delayElapsed(), .none)
    }

    func testFilterChangeAndClosingTheWindowCancelTheTimer() {
        var schedule = ProcessListCloseSchedule.idle
        _ = schedule.handle(.showNotice(closeAfter: 3))
        XCTAssertEqual(schedule.cancelForUser(), .cancel)
        XCTAssertEqual(schedule.delayElapsed(), .none)

        _ = schedule.handle(.showNotice(closeAfter: 3))
        XCTAssertEqual(schedule.cancelForUser(), .cancel)
        XCTAssertEqual(schedule.cancelForUser(), .none)
    }
}
