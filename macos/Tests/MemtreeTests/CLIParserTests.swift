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
        XCTAssertTrue(CLIHelp.text.contains("memtree tree 123"))
        XCTAssertTrue(CLIHelp.text.contains("memtree tree node --depth 2"))
        XCTAssertTrue(CLIHelp.text.contains("--min-mem"))
        XCTAssertTrue(CLIHelp.text.contains("50M"))
    }

    func testJSONFlagBeforeCommand() throws {
        let invocation = try CLIParser.parse(["memtree", "--json", "status"])
        XCTAssertTrue(invocation.json)
        XCTAssertEqual(invocation.command, .status)
    }

    func testTopSortFlags() throws {
        let memory = try CLIParser.parse(["memtree", "top", "--mem"])
        XCTAssertEqual(memory.command, .top(sort: .memory, group: nil, count: nil, includeMembers: false))
        let cpu = try CLIParser.parse(["memtree", "top", "--cpu"])
        XCTAssertEqual(cpu.command, .top(sort: .cpu, group: nil, count: nil, includeMembers: false))
        let defaultSort = try CLIParser.parse(["memtree", "top"])
        XCTAssertEqual(defaultSort.command, .top(sort: .memory, group: nil, count: nil, includeMembers: false))
        let grouped = try CLIParser.parse(["memtree", "top", "--group", "Google Chrome"])
        XCTAssertEqual(grouped.command, .top(sort: .memory, group: "Google Chrome", count: nil, includeMembers: false))
    }

    func testTopGroupRequiresName() {
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "top", "--group"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingGroupName)
        }
    }

    func testTreePNG() throws {
        let invocation = try CLIParser.parse([
            "memtree", "tree", "--png", "out.png", "--open", "--cpu"
        ])
        XCTAssertEqual(
            invocation.command,
            .treeImage(png: "out.png", openAfterWrite: true, cpu: true)
        )
    }

    func testProcessTreeDefaultsToEveryProcessByMemory() throws {
        let invocation = try CLIParser.parse(["memtree", "tree"])
        XCTAssertEqual(
            invocation.command,
            .tree(selector: nil, depth: nil, minimumMemory: nil, sort: .mem)
        )
    }

    func testProcessTreeReadsPIDNameDepthSizeAndSort() throws {
        let named = try CLIParser.parse([
            "memtree", "--json", "tree", "node", "--depth", "2", "--min-mem", "50M", "--sort", "cpu"
        ])
        XCTAssertTrue(named.json)
        XCTAssertEqual(
            named.command,
            .tree(selector: .name("node"), depth: 2, minimumMemory: 50 * 1024 * 1024, sort: .cpu)
        )
        let pid = try CLIParser.parse(["memtree", "tree", "123", "--sort", "pid"])
        XCTAssertEqual(
            pid.command,
            .tree(selector: .pid(123), depth: nil, minimumMemory: nil, sort: .pid)
        )
    }

    func testProcessTreeRejectsFiltersThatDoNotBelong() {
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--depth"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingOptionValue("--depth"))
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--depth", "0"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidTreeDepth("0"))
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--sort", "name"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidTreeSort("name"))
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--min-mem", "50X"])) { error in
            XCTAssertEqual(error as? CLIParseError, .invalidSize("50X"))
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--png", "out.png", "--depth", "2"])) { error in
            XCTAssertEqual(error as? CLIParseError, .treeImageExcludesFilters)
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--open"])) { error in
            XCTAssertEqual(error as? CLIParseError, .openRequiresPNG)
        }
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "top", "--depth", "2"])) { error in
            XCTAssertEqual(error as? CLIParseError, .optionOnlyForTree("--depth"))
        }
    }

    func testTreeRequiresPNGPath() {
        XCTAssertThrowsError(try CLIParser.parse(["memtree", "tree", "--png"])) { error in
            XCTAssertEqual(error as? CLIParseError, .missingPNGPath)
        }
    }

    func testHistoryBuckets() throws {
        let one = try CLIParser.parse(["memtree", "history", "--1m"])
        XCTAssertEqual(one.command, .history(bucket: .oneMinute, count: nil, since: nil))
        let five = try CLIParser.parse(["memtree", "--json", "history", "--5m"])
        XCTAssertTrue(five.json)
        XCTAssertEqual(five.command, .history(bucket: .fiveMinute, count: nil, since: nil))
        let after = try CLIParser.parse(["memtree", "status", "--json"])
        XCTAssertTrue(after.json)
        XCTAssertEqual(after.command, .status)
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
