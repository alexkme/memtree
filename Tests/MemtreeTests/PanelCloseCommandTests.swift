import XCTest
@testable import MemtreeCore

final class PanelCloseCommandTests: XCTestCase {
    func testEscapeKeyCodeClosesWithAKoreanCharacter() {
        XCTAssertEqual(PanelCloseCommand.escapeKeyCode, 0x35)
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: 0x35, characters: "ㄱ",
                command: false, option: false, control: false, shift: false
            ),
            .escape
        )
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: 0x35, characters: nil,
                command: false, option: false, control: false, shift: false
            ),
            .escape
        )
    }

    func testShiftEscapeStillCloses() {
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: PanelCloseCommand.escapeKeyCode, characters: "\u{1b}",
                command: false, option: false, control: false, shift: true
            ),
            .escape
        )
    }

    func testModifiedEscapeDoesNotClose() {
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x35, characters: "\u{1b}",
            command: true, option: false, control: false, shift: false
        ))
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x35, characters: nil,
            command: false, option: true, control: false, shift: false
        ))
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x35, characters: nil,
            command: false, option: false, control: true, shift: false
        ))
    }

    func testCommandWByKeyCodeWhenTheCharacterIsKorean() {
        XCTAssertEqual(PanelCloseCommand.ansiW, 0x0D)
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: 0x0D, characters: "ㅈ",
                command: true, option: false, control: false, shift: false
            ),
            .commandW
        )
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: 0x0D, characters: nil,
                command: true, option: false, control: false, shift: false
            ),
            .commandW
        )
    }

    func testCommandWByCharacterWhenKeyCodeIsUnknown() {
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: 0, characters: "w",
                command: true, option: false, control: false, shift: false
            ),
            .commandW
        )
        XCTAssertEqual(
            PanelCloseCommand.resolve(
                keyCode: 0, characters: "W",
                command: true, option: false, control: false, shift: false
            ),
            .commandW
        )
    }

    func testCommandWRequiresCommandOnly() {
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x0D, characters: "w",
            command: false, option: false, control: false, shift: false
        ))
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x0D, characters: "w",
            command: true, option: true, control: false, shift: false
        ))
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x0D, characters: "w",
            command: true, option: false, control: true, shift: false
        ))
        XCTAssertNil(PanelCloseCommand.resolve(
            keyCode: 0x0D, characters: "w",
            command: true, option: false, control: false, shift: true
        ))
    }
}
