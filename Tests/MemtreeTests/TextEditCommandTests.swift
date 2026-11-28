import XCTest
@testable import MemtreeCore

final class TextEditCommandTests: XCTestCase {
    func testCommandCCopiesEvenWhenTheCharacterIsKorean() {
        XCTAssertEqual(
            TextEditCommand.resolve(
                keyCode: TextEditCommand.ansiC, characters: "ㅊ",
                command: true, option: false, control: false, shift: false
            ),
            .copy
        )
        XCTAssertEqual(
            TextEditCommand.resolve(
                keyCode: 0, characters: "c",
                command: true, option: false, control: false, shift: false
            ),
            .copy
        )
    }

    func testCommandASelectsAll() {
        XCTAssertEqual(
            TextEditCommand.resolve(
                keyCode: TextEditCommand.ansiA, characters: "ㅁ",
                command: true, option: false, control: false, shift: false
            ),
            .selectAll
        )
    }

    func testExtraModifiersAreNotCopy() {
        XCTAssertNil(TextEditCommand.resolve(
            keyCode: TextEditCommand.ansiC, characters: "c",
            command: true, option: true, control: false, shift: false
        ))
        XCTAssertNil(TextEditCommand.resolve(
            keyCode: TextEditCommand.ansiA, characters: "a",
            command: false, option: false, control: false, shift: false
        ))
    }
}
