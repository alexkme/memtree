import XCTest
@testable import MemtreeCore

final class ProcessAdapterTests: XCTestCase {
    func testNodeScriptUsesTheProjectDirectory() {
        let input = node(argv: ["/usr/local/bin/node", "/work/mad-api-v2/apps/api/main.js"])
        let presentation = NodeProcessAdapter().presentation(for: input)
        XCTAssertEqual(presentation?.displayName, "mad-api-v2")
        XCTAssertEqual(presentation?.subtitle, "node")
    }

    func testNodeBinStubUsesTheToolName() {
        let input = node(argv: ["node", "/work/app/node_modules/.bin/vite", "dev"])
        let presentation = NodeProcessAdapter().presentation(for: input)
        XCTAssertEqual(presentation?.displayName, "vite")
        XCTAssertEqual(presentation?.subtitle, "node")
    }

    func testNodeSkipsRuntimeFlagsBeforeTheScript() {
        let input = node(argv: [
            "node",
            "--max-old-space-size=2048",
            "-r", "/work/preload.js",
            "/work/mad-api-v2/apps/api/main.js"
        ])
        XCTAssertEqual(NodeProcessAdapter().presentation(for: input)?.displayName, "mad-api-v2")
    }

    func testNodeKeepsASpecificScriptName() {
        let input = node(argv: ["node", "/work/services/RunnerService.js"])
        XCTAssertEqual(NodeProcessAdapter().presentation(for: input)?.displayName, "RunnerService")
    }

    func testNodeUsesRewrittenArgv0AsTheTitle() {
        let title = "PM2 v5.2.2: God Daemon (/var/pm2)"
        let presentation = NodeProcessAdapter().presentation(for: node(argv: [title]))
        XCTAssertEqual(presentation?.displayName, title)
        XCTAssertEqual(presentation?.subtitle, "node")
    }

    func testNodeUsesARewrittenCommandLine() {
        let command = "node /work/app/main.js"
        XCTAssertEqual(NodeProcessAdapter().presentation(for: node(argv: [command]))?.displayName, command)
    }

    func testNodeWithoutAScriptKeepsTheOriginalName() {
        XCTAssertNil(NodeProcessAdapter().presentation(for: node(argv: ["node"])))
    }

    func testDenoUsesTheScriptNotTheSubcommand() {
        let input = ProcessAdapterInput(
            executablePath: "/opt/deno",
            argv: ["deno", "run", "--allow-net", "/work/tools/fetch.ts"],
            ppid: 1,
            parentPath: nil,
            parentName: "zsh"
        )
        let presentation = NodeProcessAdapter().presentation(for: input)
        XCTAssertEqual(presentation?.displayName, "fetch")
        XCTAssertEqual(presentation?.subtitle, "deno")
    }

    func testBunUsesTheScript() {
        let input = ProcessAdapterInput(
            executablePath: "/opt/bun",
            argv: ["bun", "/work/jobs/render.ts"],
            ppid: 1,
            parentPath: nil,
            parentName: nil
        )
        XCTAssertEqual(NodeProcessAdapter().presentation(for: input)?.displayName, "render")
        XCTAssertEqual(NodeProcessAdapter().presentation(for: input)?.subtitle, "bun")
    }

    func testPythonModuleAndScriptFileName() {
        let module = ProcessAdapterInput(
            executablePath: "/opt/python3.13",
            argv: ["python3.13", "-u", "-m", "http.server", "8080"],
            ppid: 1,
            parentPath: nil,
            parentName: nil
        )
        let moduleName = PythonProcessAdapter().presentation(for: module)
        XCTAssertEqual(moduleName?.displayName, "http.server")
        XCTAssertEqual(moduleName?.subtitle, "python3.13")

        let script = ProcessAdapterInput(
            executablePath: "/Frameworks/Python.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python",
            argv: ["Python", "/work/tools/app.py"],
            ppid: 4,
            parentPath: "/usr/local/bin/node",
            parentName: "node"
        )
        let file = PythonProcessAdapter().presentation(for: script)
        XCTAssertEqual(file?.displayName, "app.py")
        XCTAssertEqual(file?.subtitle, "Python")
        XCTAssertNil(PythonProcessAdapter().presentation(for: ProcessAdapterInput(
            executablePath: "/usr/bin/python3",
            argv: ["python3", "-c", "print(1)"],
            ppid: 1,
            parentPath: nil,
            parentName: nil
        )))
        XCTAssertTrue(PythonProcessAdapter().mightMatch(executablePath: "/opt/python3.9"))
        XCTAssertFalse(PythonProcessAdapter().mightMatch(executablePath: "/opt/python3.9-config"))
    }

    func testUnmatchedExecutableIsLeftAlone() {
        let input = ProcessAdapterInput(
            executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            argv: ["Google Chrome", "--type=renderer"],
            ppid: 1,
            parentPath: nil,
            parentName: nil
        )
        XCTAssertFalse(ProcessAdapterRegistry.builtIn.mightMatch(executablePath: input.executablePath))
        XCTAssertNil(ProcessAdapterRegistry.builtIn.presentation(for: input))
    }

    func testDisplayNameBecomesTheTreemapLabel() {
        let node = ProcessSample(
            pid: 7,
            ppid: 1,
            uid: 501,
            name: "node",
            path: "/usr/local/bin/node",
            footprint: 100,
            displayName: "mad-api-v2",
            subtitle: "node"
        )
        let groups = ProcessGrouping.group([node])
        XCTAssertEqual(groups.map(\.name), ["mad-api-v2"])
        XCTAssertEqual(groups[0].members[0].name, "mad-api-v2")
        XCTAssertEqual(groups[0].members[0].subtitle, "node")

        let python = ProcessSample(
            pid: 3,
            ppid: 1,
            uid: 501,
            name: "Python",
            path: "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python",
            footprint: 20,
            displayName: "http.server",
            subtitle: "Python"
        )
        XCTAssertEqual(ProcessGrouping.group([python]).map(\.name), ["http.server"])
    }

    func testSearchMatchesAdaptedNameAndSubtitle() {
        let group = ProcessGroup(
            id: "named:worker",
            name: "worker",
            category: .other,
            footprint: 10,
            cpuPercent: nil,
            childCount: 1,
            pids: [7],
            unreadableCount: 0,
            members: [
                GroupMember(
                    pid: 7,
                    uid: 1,
                    name: "worker",
                    path: "/usr/local/bin/node",
                    footprint: 10,
                    cpuPercent: nil,
                    subtitle: "runtime-node"
                )
            ]
        )
        XCTAssertEqual(TreemapSearch.hits(matching: "worker", groups: [group], mode: .memory).first?.title, "worker")
        XCTAssertEqual(TreemapSearch.hits(matching: "runtime-node", groups: [group], mode: .memory).first?.memberPID, 7)
    }

    func testNameIsComputedOncePerProcess() {
        let cache = ProcessPresentationCache()
        var reads = 0
        let started = Date(timeIntervalSince1970: 10)
        let sample = ProcessSample(
            pid: 5,
            ppid: 1,
            uid: 1,
            name: "node",
            path: "/usr/local/bin/node",
            footprint: 1,
            startedAt: started
        )
        let argv: (Int32) -> [String]? = { _ in
            reads += 1
            return ["node", "/work/mad-api-v2/apps/api/main.js"]
        }
        let once = ProcessNaming.annotate([sample], cache: cache, argvOfPID: argv)
        let twice = ProcessNaming.annotate([sample], cache: cache, argvOfPID: argv)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(once.first?.displayName, "mad-api-v2")
        XCTAssertEqual(twice.first?.displayName, "mad-api-v2")
        XCTAssertEqual(twice.first?.subtitle, "node")

        var restarted = sample
        restarted.startedAt = Date(timeIntervalSince1970: 99)
        _ = ProcessNaming.annotate([restarted], cache: cache, argvOfPID: argv)
        XCTAssertEqual(reads, 2)

        reads = 0
        let chrome = ProcessSample(
            pid: 8,
            ppid: 1,
            uid: 1,
            name: "Google Chrome",
            path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            footprint: 1
        )
        let untouched = ProcessNaming.annotate([chrome], cache: ProcessPresentationCache(), argvOfPID: argv)
        XCTAssertEqual(reads, 0)
        XCTAssertNil(untouched.first?.displayName)
    }

    private func node(argv: [String]) -> ProcessAdapterInput {
        ProcessAdapterInput(
            executablePath: "/usr/local/bin/node",
            argv: argv,
            ppid: 1,
            parentPath: nil,
            parentName: nil
        )
    }
}
