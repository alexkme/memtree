import ImageIO
import XCTest
@testable import MemtreeCore

final class ProcessGroupingTests: XCTestCase {
    func testChromeAndCursorHelpersJoinParentApp() {
        let samples = [
            ProcessSample(pid: 1, ppid: 0, uid: 501, name: "Google Chrome", path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", footprint: 1_000),
            ProcessSample(pid: 2, ppid: 1, uid: 501, name: "Google Chrome Helper", path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", footprint: 2_000),
            ProcessSample(pid: 3, ppid: 0, uid: 501, name: "Cursor", path: "/Applications/Cursor.app/Contents/MacOS/Cursor", footprint: 500),
            ProcessSample(pid: 4, ppid: 3, uid: 501, name: "Cursor Helper", path: "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper.app/Contents/MacOS/Cursor Helper", footprint: 700)
        ]
        let groups = ProcessGrouping.group(samples)
        let chrome = groups.first { $0.name == "Google Chrome" }
        let cursor = groups.first { $0.name == "Cursor" }
        XCTAssertEqual(chrome?.footprint, 3_000)
        XCTAssertEqual(chrome?.childCount, 2)
        XCTAssertEqual(chrome?.category, .browser)
        XCTAssertEqual(cursor?.footprint, 1_200)
        XCTAssertEqual(cursor?.category, .developer)
        XCTAssertEqual(groups.count, 2)
        let members = GroupDetail.ordered(chrome?.members ?? [], sort: .memory)
        XCTAssertEqual(members.map(\.pid), [2, 1])
        XCTAssertEqual(members[0].name, "Google Chrome Helper")
        XCTAssertEqual(members[1].cpuPercent, nil)
        let withCPU = ProcessGrouping.group(samples, cpuPercentByPID: [1: 1.5])
        let cpuMember = withCPU.first { $0.name == "Google Chrome" }?.members.first { $0.pid == 1 }
        XCTAssertEqual(cpuMember?.cpuPercent ?? 0, 1.5, accuracy: 0.001)
        let detail = GroupDetail.text(group: chrome!, sort: .memory)
        XCTAssertTrue(detail.contains("Google Chrome Helper"))
        XCTAssertTrue(detail.contains("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"))
        let json = TopFormat.json(groups: groups, sort: .memory)
        XCTAssertFalse(json.contains("\"members\""))
        XCTAssertTrue(json.contains("\"memoryBytes\""))
        XCTAssertFalse(json.contains("\"footprint\""))
        XCTAssertTrue(TopFormat.json(groups: groups, sort: .memory, includeMembers: true).contains("\"members\""))
        XCTAssertEqual(GroupDetail.lookup(groups, query: "chrome"), .found(chrome!))
        XCTAssertEqual(GroupDetail.lookup(groups, query: "o"), .ambiguous(["Cursor", "Google Chrome"]))
    }

    func testVMChildrenJoinParent() {
        let samples = [
            ProcessSample(pid: 10, ppid: 1, uid: 501, name: "colima", path: "/opt/homebrew/bin/colima", footprint: 100),
            ProcessSample(pid: 11, ppid: 10, uid: 501, name: "qemu-system-aarch64", path: "/opt/homebrew/bin/qemu-system-aarch64", footprint: 500)
        ]
        let groups = ProcessGrouping.group(samples)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].name, "colima")
        XCTAssertEqual(groups[0].category, .vm)
        XCTAssertEqual(groups[0].footprint, 600)
        XCTAssertEqual(groups[0].childCount, 2)
    }

    func testUnreadablePathDoesNotInheritTheWorkingDirectory() {
        let samples = [
            ProcessSample(pid: 10, ppid: 1, uid: 501, name: "chrome_crashpad_handler", path: "", footprint: 10),
            ProcessSample(pid: 11, ppid: 1, uid: 501, name: "memtree", path: "/tmp/memtree", footprint: 20)
        ]
        let groups = ProcessGrouping.group(samples)
        let crashpad = groups.first { $0.members.contains { $0.pid == 10 } }
        XCTAssertEqual(crashpad?.name, "chrome_crashpad_handler")
        XCTAssertEqual(groups.first { $0.members.contains { $0.pid == 11 } }?.name, "memtree")
        let recovered = ProcessSample(
            pid: 12,
            ppid: 1,
            uid: 501,
            name: "chrome_crashpad_handler",
            path: "/Applications/OpenBot.app/Contents/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler",
            footprint: 5
        )
        XCTAssertEqual(ProcessGrouping.group([recovered])[0].name, "OpenBot")
    }

    func testUnrelatedChildStaysSeparateAndSystemIsGrouped() {
        let samples = [
            ProcessSample(pid: 0, ppid: 0, uid: 0, name: "kernel_task", path: "", footprint: nil),
            ProcessSample(pid: 20, ppid: 1, uid: 0, name: "runningboardd", path: "/usr/libexec/runningboardd", footprint: 50),
            ProcessSample(pid: 30, ppid: 1, uid: 501, name: "Terminal", path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", footprint: 80),
            ProcessSample(pid: 31, ppid: 30, uid: 501, name: "node", path: "/usr/local/bin/node", footprint: 40)
        ]
        let groups = ProcessGrouping.group(samples)
        let system = groups.first { $0.name == "System" }
        XCTAssertEqual(system?.unreadableCount, 1)
        XCTAssertEqual(system?.footprint, 50)
        XCTAssertEqual(system?.category, .system)
        XCTAssertNotNil(groups.first { $0.name == "node" })
        XCTAssertEqual(groups.first { $0.name == "Terminal" }?.category, .developer)
    }

    func testCodeSignCloneJoinsTheRealApp() {
        let samples = [
            ProcessSample(
                pid: 1,
                ppid: 0,
                uid: 501,
                name: "Google Chrome",
                path: "/private/var/folders/x/X/com.google.Chrome.code_sign_clone/code_sign_clone.abc/Google Chrome.app.bundle/Contents/MacOS/Google Chrome",
                footprint: 700
            ),
            ProcessSample(
                pid: 2,
                ppid: 1,
                uid: 501,
                name: "Google Chrome Helper",
                path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
                footprint: 300
            )
        ]
        let groups = ProcessGrouping.group(samples)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].name, "Google Chrome")
        XCTAssertEqual(groups[0].footprint, 1_000)
        XCTAssertEqual(groups[0].category, .browser)
    }

    func testVirtualMachineUsesFullExecutableName() {
        let samples = [
            ProcessSample(
                pid: 9,
                ppid: 1,
                uid: 0,
                name: "com.apple.Virtualization.Virtua",
                path: "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine",
                footprint: 700
            )
        ]
        let groups = ProcessGrouping.group(samples)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].name, "Virtual Machine")
        XCTAssertEqual(groups[0].category, .vm)
    }

    func testInputMethodAgentsAreNotVirtualMachines() {
        let samples = [
            ProcessSample(
                pid: 1,
                ppid: 1,
                uid: 501,
                name: "TextInputMenuAgent",
                path: "/System/Library/CoreServices/TextInputMenuAgent.app/Contents/MacOS/TextInputMenuAgent",
                footprint: 10
            ),
            ProcessSample(
                pid: 2,
                ppid: 1,
                uid: 0,
                name: "imklaunchagent",
                path: "/System/Library/Frameworks/InputMethodKit.framework/Resources/imklaunchagent",
                footprint: 10
            )
        ]
        let groups = ProcessGrouping.group(samples)
        XCTAssertEqual(groups.first { $0.name == "TextInputMenuAgent" }?.category, .app)
        XCTAssertNil(groups.first { $0.name == "imklaunchagent" })
        XCTAssertEqual(groups.first { $0.name == "System" }?.category, .system)
        XCTAssertFalse(groups.contains { $0.category == .vm })
    }

    func testCPUPercentsAreShareOfTheMachine() {
        let previous = ProcessCPUBaseline(
            takenAt: Date(timeIntervalSince1970: 0),
            nanosByPID: [7: 0]
        )
        let samples = [
            ProcessSample(pid: 7, ppid: 1, uid: 501, name: "job", path: "/tmp/job", footprint: 1, cpuNanos: 1_000_000_000)
        ]
        let percents = ProcessCPU.percents(
            previous: previous,
            samples: samples,
            now: Date(timeIntervalSince1970: 1),
            logicalCPU: 10
        )
        XCTAssertEqual(percents[7] ?? -1, 10, accuracy: 0.001)
        XCTAssertTrue(
            ProcessCPU.percents(previous: previous, samples: samples, now: Date(timeIntervalSince1970: 0.01), logicalCPU: 10).isEmpty
        )
    }
}

final class TreemapPagingTests: XCTestCase {
    private func items(_ count: Int) -> [TreemapItem] {
        (1...count).map { index in
            TreemapItem(
                id: "\(index)",
                name: "앱\(index)",
                value: Double(count - index + 1),
                category: .app,
                childCount: 1,
                pid: Int32(index)
            )
        }
    }

    func testFirstPageKeepsTwentyAndOther() {
        let page = TreemapPaging.page(items: items(45), offset: 0)
        XCTAssertEqual(page.count, 21)
        XCTAssertEqual(page.last?.isOther, true)
        XCTAssertEqual(page.last?.name, "Other")
        XCTAssertEqual(page[0].name, "앱1")
    }

    func testOtherOpensTheNextRankWindow() {
        let page = TreemapPaging.page(items: items(45), offset: 20)
        XCTAssertEqual(page.count, 21)
        XCTAssertEqual(page[0].name, "앱21")
        XCTAssertEqual(page[19].name, "앱40")
        XCTAssertEqual(page.last?.isOther, true)
    }

    func testLastPageHasNoOther() {
        let page = TreemapPaging.page(items: items(25), offset: 20)
        XCTAssertEqual(page.count, 5)
        XCTAssertFalse(page.contains { $0.isOther })
    }

    func testLargerPageDrawsFortyBeforeOther() {
        let page = TreemapPaging.page(items: items(70), offset: 0, pageSize: 40)
        XCTAssertEqual(page.count, 41)
        XCTAssertEqual(page[39].name, "앱40")
        XCTAssertEqual(page.last?.isOther, true)
        XCTAssertEqual(TreemapPaging.breadcrumbs(offset: 40, pageSize: 40).map(\.offset), [0, 40])
        let area = 960.0 * 520.0
        XCTAssertEqual(TreemapCount.dynamicCount(area: area, coefficient: 0.04), 28)
        XCTAssertEqual(TreemapCount.dynamicCount(area: 0, coefficient: 0.04), TreemapPaging.pageSize)
        XCTAssertEqual(TreemapCount.dynamicCount(area: 10_000_000, coefficient: 1), TreemapCount.maximum)
        XCTAssertEqual(TreemapCount.clampedCoefficient(0.001), TreemapCount.minimumCoefficient)
    }

    func testBreadcrumbs() {
        XCTAssertEqual(TreemapPaging.breadcrumbs(offset: 0).map(\.title), ["All"])
        XCTAssertEqual(TreemapPaging.breadcrumbs(offset: 40).map(\.offset), [0, 20, 40])
    }
}

final class ProcessArgumentTests: XCTestCase {
    func testParsesArgumentsAndStopsBeforeTheEnvironment() {
        var data = [UInt8]()
        data.append(contentsOf: [2, 0, 0, 0])
        data.append(contentsOf: Array("exec-path".utf8))
        data.append(0)
        data.append(0)
        data.append(contentsOf: Array("prog".utf8))
        data.append(0)
        data.append(contentsOf: Array("file name.js".utf8))
        data.append(0)
        data.append(contentsOf: Array("ENV=secret".utf8))
        data.append(0)
        XCTAssertEqual(ProcessArguments.executablePath(parsing: data), nil)
        var absolute = [UInt8]()
        absolute.append(contentsOf: [1, 0, 0, 0])
        absolute.append(contentsOf: Array("/Applications/OpenBot.app/Helpers/chrome_crashpad_handler".utf8))
        absolute.append(0)
        XCTAssertEqual(
            ProcessArguments.executablePath(parsing: absolute),
            "/Applications/OpenBot.app/Helpers/chrome_crashpad_handler"
        )
        XCTAssertEqual(ProcessArguments.argv(parsing: data), ["prog", "file name.js"])
        XCTAssertEqual(ProcessArguments.display(["prog", "file name.js"]), "\"file name.js\"")
        XCTAssertEqual(ProcessArguments.display(["prog"]), "—")
        XCTAssertEqual(ProcessArguments.display(nil), "Unknown")
    }

    /// process.title이 argv 영역을 한 줄로 덮고 argc만 예전 값으로 남는 경우.
    /// ps -o command는 그 제목을 보여주고, 뒤의 빈 슬롯과 환경 변수는 넣지 않는다.
    func testRewrittenArgumentVectorMatchesPSCommand() {
        let title = "PM2 v5.2.2: God Daemon (/var/pm2)"
        var daemon = [UInt8]()
        daemon.append(contentsOf: [2, 0, 0, 0])
        daemon.append(contentsOf: Array("/usr/local/bin/node".utf8))
        daemon.append(0)
        daemon.append(contentsOf: [UInt8](repeating: 0, count: 8))
        daemon.append(contentsOf: Array(title.utf8))
        daemon.append(0)
        daemon.append(0)
        daemon.append(contentsOf: Array("SILENT=true".utf8))
        daemon.append(0)
        XCTAssertEqual(ProcessArguments.executablePath(parsing: daemon), "/usr/local/bin/node")
        XCTAssertEqual(ProcessArguments.argv(parsing: daemon), [title])
        XCTAssertEqual(ProcessArguments.display([title]), title)
        XCTAssertEqual(ProcessArguments.display([title, ""]), title)

        let command = "node /work/app/main.js"
        var child = [UInt8]()
        child.append(contentsOf: [2, 0, 0, 0])
        child.append(contentsOf: Array("/usr/local/bin/node".utf8))
        child.append(0)
        child.append(contentsOf: [UInt8](repeating: 0, count: 4))
        child.append(contentsOf: Array(command.utf8))
        child.append(0)
        child.append(0)
        child.append(contentsOf: Array("pmx_module=true".utf8))
        child.append(0)
        XCTAssertEqual(ProcessArguments.argv(parsing: child), [command])
        XCTAssertEqual(ProcessArguments.display([command]), command)
    }

    func testDetailSortsByMemoryPathAndElapsed() {
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 5_000)
        let members = [
            GroupMember(pid: 1, uid: 1, name: "b", path: "/tmp/b", footprint: 10, cpuPercent: 1, startedAt: newer),
            GroupMember(pid: 2, uid: 1, name: "a", path: "/tmp/a", footprint: 50, cpuPercent: 9, startedAt: older),
            GroupMember(pid: 3, uid: 1, name: "c", path: "/tmp/c", footprint: nil, cpuPercent: nil, startedAt: nil)
        ]
        XCTAssertEqual(GroupDetail.ordered(members, sort: MemberSort(order: .memory, ascending: true)).map(\.pid), [3, 1, 2])
        XCTAssertEqual(GroupDetail.ordered(members, sort: MemberSort(order: .cpu, ascending: false)).map(\.pid), [2, 1, 3])
        XCTAssertEqual(GroupDetail.ordered(members, sort: MemberSort(order: .path, ascending: true)).map(\.pid), [2, 1, 3])
        XCTAssertEqual(GroupDetail.ordered(members, sort: MemberSort(order: .elapsed, ascending: false)).map(\.pid), [2, 1, 3])
        XCTAssertEqual(ElapsedFormat.string(since: newer, now: newer.addingTimeInterval(45)), "45s")
        XCTAssertEqual(ElapsedFormat.string(since: newer, now: newer.addingTimeInterval(3_600 + 120)), "1h 2m")
        XCTAssertEqual(ElapsedFormat.string(since: newer, now: newer.addingTimeInterval(86_400 * 2 + 3_600)), "2d 1h")
        XCTAssertEqual(ElapsedFormat.string(since: nil, now: newer), "—")
    }

    func testCurrentUserNameAndSignalGuards() {
        let name = AccountName.display(uid: getuid())
        XCTAssertFalse(name.isEmpty)
        XCTAssertEqual(ProcessSignal.send(pid: 0, signal: SIGTERM), .rejected)
        XCTAssertEqual(ProcessSignal.send(pid: 1, signal: SIGKILL), .rejected)
        XCTAssertEqual(ProcessSignal.send(pid: 50, signal: SIGINT), .rejected)
    }

    func testSelfArgumentsAreReadable() {
        let argv = ProcessArguments.argv(pid: Int32(ProcessInfo.processInfo.processIdentifier))
        XCTAssertNotNil(argv)
        XCTAssertFalse(argv?.first?.isEmpty ?? true)
    }
}

final class SquarifyTests: XCTestCase {
    func testSingleTileFillsBounds() {
        let bounds = TreemapRect(x: 0, y: 0, width: 200, height: 100)
        let tiles = Squarify.layout(values: [(id: "a", value: 5)], in: bounds)
        XCTAssertEqual(tiles.count, 1)
        XCTAssertEqual(tiles[0].rect.width, 200, accuracy: 0.001)
        XCTAssertEqual(tiles[0].rect.height, 100, accuracy: 0.001)
    }

    func testAreasMatchValues() {
        let bounds = TreemapRect(x: 0, y: 0, width: 400, height: 200)
        let tiles = Squarify.layout(
            values: [(id: "a", value: 3), (id: "b", value: 1), (id: "c", value: 1)],
            in: bounds
        )
        let area = tiles.reduce(0) { $0 + $1.rect.area }
        XCTAssertEqual(area, bounds.area, accuracy: 1)
        let a = tiles.first { $0.id == "a" }!
        let b = tiles.first { $0.id == "b" }!
        XCTAssertEqual(a.rect.area / b.rect.area, 3, accuracy: 0.05)
        XCTAssertTrue(tiles.allSatisfy { $0.rect.width > 0 && $0.rect.height > 0 })
    }

    func testLargestTileSitsTowardTheTopLeft() {
        let bounds = TreemapRect(x: 0, y: 0, width: 784, height: 480)
        let tiles = Squarify.layout(
            values: [
                (id: "node", value: 9.8), (id: "cursor", value: 8), (id: "vm", value: 7.5),
                (id: "other", value: 5.6), (id: "chrome", value: 4.4), (id: "notion", value: 2.1)
            ],
            in: bounds
        )
        let node = tiles.first { $0.id == "node" }!
        let cursor = tiles.first { $0.id == "cursor" }!
        XCTAssertEqual(node.rect.x, bounds.x, accuracy: 0.01)
        XCTAssertEqual(node.rect.y + node.rect.height, bounds.y + bounds.height, accuracy: 0.01)
        XCTAssertGreaterThan(node.rect.y, cursor.rect.y)
    }
}

final class TreemapRendererTests: XCTestCase {
    func testWeakLogScaleNarrowsTheGapWithoutFlatteningIt() {
        let large = 10_000.0
        let small = 200.0
        let linear = large / small
        let scaled = TreemapScale.areaWeight(large) / TreemapScale.areaWeight(small)
        XCTAssertLessThan(scaled, linear)
        XCTAssertGreaterThan(scaled, linear * 0.4)
    }

    func testLinearExponentKeepsTheValueRatio() {
        let large = 10_000.0
        let small = 200.0
        let ratio = TreemapScale.areaWeight(large, exponent: 1) / TreemapScale.areaWeight(small, exponent: 1)
        XCTAssertEqual(ratio, large / small, accuracy: 0.001)
        XCTAssertEqual(TreemapScale.clamped(0.1), TreemapScale.minimumExponent)
        XCTAssertEqual(TreemapScale.clamped(1.4), TreemapScale.maximumExponent)
    }

    func testLongNameTruncatesToTheTileWidth() {
        let width: CGFloat = 46
        let text = TreemapRenderer.fittingText("LogiPluginService", size: 11, width: width)
        XCTAssertEqual(text?.hasSuffix("…"), true)
        XCTAssertLessThan(text?.count ?? 0, "LogiPluginService".count)
        XCTAssertLessThanOrEqual(TreemapRenderer.textWidth(text ?? "", size: 11), width)
    }

    func testNameThatFitsStaysWhole() {
        XCTAssertEqual(TreemapRenderer.fittingText("Finder", size: 12, width: 80), "Finder")
    }

    func testTinyTileOmitsTheName() {
        XCTAssertNil(TreemapRenderer.fittingText("watchman", size: 12, width: 8))
    }

    func testGroupedTileShowsTheProcessCountWhenItFits() {
        let tile = DrawTile(
            id: "proc:node",
            name: "node",
            valueText: "1.1GB",
            category: .developer,
            isOther: false,
            rect: TreemapRect(x: 0, y: 0, width: 200, height: 80),
            processCount: 59
        )
        XCTAssertEqual(TreemapRenderer.tileTitle(tile, size: 12, width: 200), "node · 59")
    }

    func testGroupedTileDropsTheCountWhenTheNameBarelyFits() {
        let tile = DrawTile(
            id: "other",
            name: "Other",
            valueText: "2GB",
            category: .other,
            isOther: true,
            rect: TreemapRect(x: 0, y: 0, width: 40, height: 40),
            processCount: 59
        )
        let width = TreemapRenderer.textWidth("Other", size: 11)
        XCTAssertEqual(TreemapRenderer.tileTitle(tile, size: 11, width: width), "Other")
        XCTAssertGreaterThan(TreemapRenderer.textWidth("Other · 59", size: 11), width)
    }

    func testSingleProcessTileOmitsTheCount() {
        let tile = DrawTile(
            id: "app:Finder",
            name: "Finder",
            valueText: "80MB",
            category: .app,
            isOther: false,
            rect: TreemapRect(x: 0, y: 0, width: 200, height: 80),
            processCount: 1
        )
        XCTAssertEqual(TreemapRenderer.tileTitle(tile, size: 12, width: 200), "Finder")
        XCTAssertEqual(
            TreemapHoverText.line(name: "Finder", valueText: "80MB", sharePercent: 4, subtitle: nil, processCount: 1, pid: 100),
            "Finder  80MB · 4% of total · PID 100"
        )
        XCTAssertEqual(
            TreemapHoverText.line(name: "node", valueText: "1.1GB", sharePercent: 12, subtitle: nil, processCount: 59, pid: nil),
            "node  1.1GB · 12% of total · 59 processes"
        )
    }

    func testWritesPNG() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memtree-test-\(UUID().uuidString).png")
        let tiles = [
            DrawTile(id: "a", name: "Cursor", valueText: "6.1GB", category: .developer, isOther: false, rect: TreemapRect(x: 0, y: 0, width: 500, height: 560)),
            DrawTile(id: "other", name: "Other", valueText: "2GB", category: .other, isOther: true, rect: TreemapRect(x: 500, y: 0, width: 300, height: 560))
        ]
        try TreemapRenderer.writePNG(tiles, to: url)
        let data = try Data(contentsOf: url)
        XCTAssertEqual(Array(data.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            XCTFail("png")
            return
        }
        XCTAssertEqual(image.width, 800)
        XCTAssertEqual(image.height, 560)
        try? FileManager.default.removeItem(at: url)
    }
}

final class ProcessCollectorTests: XCTestCase {
    func testSelfFootprintAndCPUTimeUnit() {
        let pid = Int32(ProcessInfo.processInfo.processIdentifier)
        let me = ProcessCollector.sample().first { $0.pid == pid }
        XCTAssertNotNil(me)
        XCTAssertGreaterThan(me?.footprint ?? 0, 1_000_000)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let microseconds = UInt64(usage.ru_utime.tv_sec) * 1_000_000 + UInt64(usage.ru_utime.tv_usec)
            + UInt64(usage.ru_stime.tv_sec) * 1_000_000 + UInt64(usage.ru_stime.tv_usec)
        let ratio = Double(me?.cpuNanos ?? 0) / Double(max(microseconds, 1))
        XCTAssertNotNil(me?.startedAt)
        XCTAssertLessThan(me?.startedAt ?? .distantFuture, Date().addingTimeInterval(1))
        XCTAssertGreaterThan(ratio, 100, "CPU time is not in nanoseconds. ratio=\(ratio)")
        XCTAssertLessThan(ratio, 5_000, "CPU time unit is not as expected. ratio=\(ratio)")
    }
}

final class TreemapSearchTests: XCTestCase {
    func testBlankQueryReturnsNothing() {
        XCTAssertTrue(TreemapSearch.hits(matching: "   ", groups: [chromeGroup()], mode: .memory).isEmpty)
    }

    func testAppNameRanksAheadOfItsHelper() {
        let hits = TreemapSearch.hits(matching: "chrome", groups: [chromeGroup(), nodeGroup()], mode: .memory)
        XCTAssertEqual(hits.map(\.title), ["Google Chrome", "Google Chrome Helper"])
        XCTAssertNil(hits[0].memberPID)
        XCTAssertEqual(hits[1].memberPID, 2)
        XCTAssertEqual(hits[0].valueText, ByteFormat.string(3_000_000_000))
        XCTAssertTrue(hits[1].subtitle.contains("PID 2"))
    }

    func testHelperQuerySkipsTheParentApp() {
        let hits = TreemapSearch.hits(matching: "helper", groups: [chromeGroup()], mode: .memory)
        XCTAssertEqual(hits.map(\.memberPID), [2])
    }

    func testPathPidAndArgumentsMatchAMember() {
        let groups = [chromeGroup()]
        XCTAssertEqual(TreemapSearch.hits(matching: "Frameworks", groups: groups, mode: .memory).first?.memberPID, 2)
        XCTAssertEqual(TreemapSearch.hits(matching: "42", groups: groups, mode: .memory).first?.memberPID, 42)
        XCTAssertEqual(TreemapSearch.hits(matching: "renderer", groups: groups, mode: .memory).first?.memberPID, 2)
    }

    func testMatchIsCaseInsensitiveAndKeepsCpuTextLinear() {
        let hits = TreemapSearch.hits(matching: "NODE", groups: [nodeGroup()], mode: .cpu)
        XCTAssertEqual(hits.first?.title, "node")
        XCTAssertEqual(hits.first?.valueText, "3.5%")
    }

    func testResultCountIsCapped() {
        let groups = (0..<12).map { index in
            ProcessGroup(
                id: "app-\(index)",
                name: "Alpha \(index)",
                category: .app,
                footprint: UInt64(index + 1),
                cpuPercent: nil,
                childCount: 1,
                pids: [Int32(index)],
                unreadableCount: 0,
                members: []
            )
        }
        XCTAssertEqual(TreemapSearch.hits(matching: "alpha", groups: groups, mode: .memory).count, TreemapSearch.resultLimit)
    }

    private func chromeGroup() -> ProcessGroup {
        ProcessGroup(
            id: "chrome",
            name: "Google Chrome",
            category: .browser,
            footprint: 3_000_000_000,
            cpuPercent: 4,
            childCount: 2,
            pids: [42, 2],
            unreadableCount: 0,
            members: [
                GroupMember(
                    pid: 42,
                    uid: 501,
                    name: "Google Chrome",
                    path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                    footprint: 1_000_000_000,
                    cpuPercent: 1,
                    arguments: ["--flag"]
                ),
                GroupMember(
                    pid: 2,
                    uid: 501,
                    name: "Google Chrome Helper",
                    path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
                    footprint: 2_000_000_000,
                    cpuPercent: 3,
                    arguments: ["--type=renderer"]
                )
            ]
        )
    }

    private func nodeGroup() -> ProcessGroup {
        ProcessGroup(
            id: "node",
            name: "node",
            category: .developer,
            footprint: 40,
            cpuPercent: 3.5,
            childCount: 1,
            pids: [9],
            unreadableCount: 0,
            members: [
                GroupMember(pid: 9, uid: 501, name: "node", path: "/usr/local/bin/node", footprint: 40, cpuPercent: 3.5)
            ]
        )
    }
}
