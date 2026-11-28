import XCTest
@testable import MemtreeCore

final class TreemapKeyCommandTests: XCTestCase {
    func testCommandFByKeyCode() {
        XCTAssertEqual(command(keyCode: TreemapKeyCommand.ansiF, characters: nil), .find)
        // Non-Latin input can report a different character for the F key.
        XCTAssertEqual(command(keyCode: TreemapKeyCommand.ansiF, characters: "ㄹ"), .find)
    }

    func testCommandFByCharacterWhenKeyCodeIsUnknown() {
        XCTAssertEqual(command(keyCode: 0, characters: "f"), .find)
        XCTAssertEqual(command(keyCode: 0, characters: "F"), .find)
    }

    func testFindRequiresCommandOnly() {
        XCTAssertNil(TreemapKeyCommand.resolve(
            keyCode: TreemapKeyCommand.ansiF, characters: "f",
            command: false, option: false, control: false, shift: false
        ))
        XCTAssertNil(command(keyCode: TreemapKeyCommand.ansiF, characters: "f", option: true))
        XCTAssertNil(command(keyCode: TreemapKeyCommand.ansiF, characters: "f", control: true))
        XCTAssertNil(command(keyCode: TreemapKeyCommand.ansiF, characters: "f", shift: true))
    }

    func testCommandComma() {
        XCTAssertEqual(command(keyCode: TreemapKeyCommand.ansiComma, characters: nil), .settings)
        XCTAssertEqual(command(keyCode: 0, characters: ","), .settings)
    }

    func testEscapeClosesSearch() {
        XCTAssertEqual(
            TreemapKeyCommand.resolve(
                keyCode: TreemapKeyCommand.escape, characters: nil,
                command: false, option: false, control: false, shift: false
            ),
            .cancel
        )
        // Shift+Esc still cancels; Command/Option/Control do not.
        XCTAssertEqual(
            TreemapKeyCommand.resolve(
                keyCode: TreemapKeyCommand.escape, characters: nil,
                command: false, option: false, control: false, shift: true
            ),
            .cancel
        )
        XCTAssertNil(
            TreemapKeyCommand.resolve(
                keyCode: TreemapKeyCommand.escape, characters: nil,
                command: true, option: false, control: false, shift: false
            )
        )
    }

    private func command(
        keyCode: UInt16,
        characters: String?,
        option: Bool = false,
        control: Bool = false,
        shift: Bool = false
    ) -> TreemapKeyCommand? {
        TreemapKeyCommand.resolve(
            keyCode: keyCode,
            characters: characters,
            command: true,
            option: option,
            control: control,
            shift: shift
        )
    }
}

final class TreemapEscapeActionTests: XCTestCase {
    func testSearchClosesFirst() {
        XCTAssertEqual(TreemapEscapeAction.resolve(searchOpen: true, processListOpen: true), .closeSearch)
        XCTAssertEqual(TreemapEscapeAction.resolve(searchOpen: true, processListOpen: false), .closeSearch)
    }

    func testProcessListClosesWhenSearchIsHidden() {
        XCTAssertEqual(TreemapEscapeAction.resolve(searchOpen: false, processListOpen: true), .closeProcessList)
    }

    func testNothingToClose() {
        XCTAssertNil(TreemapEscapeAction.resolve(searchOpen: false, processListOpen: false))
    }
}

final class ProcessListEscapeActionTests: XCTestCase {
    func testContextMenuEscapeDoesNotCloseTheWindow() {
        XCTAssertEqual(ProcessListEscapeAction.resolve(contextMenuOpen: true, filterOpen: false), .closeMenu)
        XCTAssertEqual(ProcessListEscapeAction.resolve(contextMenuOpen: true, filterOpen: true), .closeMenu)
    }

    func testFilterClosesBeforeTheWindow() {
        XCTAssertEqual(ProcessListEscapeAction.resolve(contextMenuOpen: false, filterOpen: true), .closeFilter)
        XCTAssertEqual(ProcessListEscapeAction.resolve(contextMenuOpen: false, filterOpen: false), .closeWindow)
    }
}
