import XCTest
@testable import MemtreeCore

final class CLIParserTests: XCTestCase {
    func testNoArgumentsLaunchesGUI() {
        XCTAssertTrue(CLIParser.isGUILaunch(["memtree"]))
        XCTAssertFalse(CLIParser.isGUILaunch(["memtree", "status"]))
        XCTAssertFalse(CLIParser.isGUILaunch(["memtree", "--help"]))
    }

    func testHelp() throws {
        let invocation = try CLIParser.parse(["memtree", "--help"])
        XCTAssertEqual(invocation.command, .help)
        XCTAssertTrue(CLIHelp.text.contains("status"))
        XCTAssertTrue(CLIHelp.text.contains("top"))
        XCTAssertTrue(CLIHelp.text.contains("tree"))
        XCTAssertTrue(CLIHelp.text.contains("history"))
    }

    func testJSONFlagBeforeCommand() throws {
        let invocation = try CLIParser.parse(["memtree", "--json", "status"])
        XCTAssertTrue(invocation.json)
        XCTAssertEqual(invocation.command, .status)
    }

    func testTopSortFlags() throws {
        let memory = try CLIParser.parse(["memtree", "top", "--mem"])
        XCTAssertEqual(memory.command, .top(sort: .memory))
        let cpu = try CLIParser.parse(["memtree", "top", "--cpu"])
        XCTAssertEqual(cpu.command, .top(sort: .cpu))
        let defaultSort = try CLIParser.parse(["memtree", "top"])
        XCTAssertEqual(defaultSort.command, .top(sort: .memory))
    }

    func testTreePNG() throws {
        let invocation = try CLIParser.parse([
            "memtree", "tree", "--png", "out.png", "--open", "--cpu"
        ])
        XCTAssertEqual(
            invocation.command,
            .tree(png: "out.png", openAfterWrite: true, cpu: true)
        )
    }

    func testTreeRequiresPNGPath() {
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--png"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingPNGPath)
        }
    }

    func testHistoryBuckets() throws {
        let one = try CLIParser.parse(["memtree", "history", "--1m"])
        XCTAssertEqual(one.command, .history(bucket: .oneMinute))
        let five = try CLIParser.parse(["memtree", "--json", "history", "--5m"])
        XCTAssertTrue(five.json)
        XCTAssertEqual(five.command, .history(bucket: .fiveMinute))
    }

    func testHistoryRequiresBucket() {
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "history"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingHistoryBucket)
        }
    }

    func testUnknownCommand() {
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "nope"])) { error in
            XCTAssertEqual(error as? CLIParseError, .unknownCommand("nope"))
        }
    }
}
