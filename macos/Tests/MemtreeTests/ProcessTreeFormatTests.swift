import XCTest
@testable import MemtreeCore

final class ProcessTreeFormatTests: XCTestCase {
    func testTreeMarksShowSiblingAndDepth() {
        let nodes = [
            node(1, name: "alpha", children: [
                node(2, name: "beta", children: [
                    node(4, name: "delta")
                ]),
                node(3, name: "gamma")
            ]),
            node(5, name: "epsilon")
        ]

        XCTAssertEqual(ProcessTreeFormat.text(nodes, color: false), """
        PID  SELF  TOTAL  CPU  NAME
          1     -      -    -  ├─ alpha
          2     -      -    -  │  ├─ beta
          4     -      -    -  │  │  └─ delta
          3     -      -    -  │  └─ gamma
          5     -      -    -  └─ epsilon
        """)
    }

    func testReadableAndUnreadableValues() {
        let nodes = [
            node(1, name: "alpha", footprint: 1_048_576, cpu: 1.5, totalFootprint: 3_145_728, totalCPU: 1.5, children: [
                node(2, name: "beta", footprint: 2_097_152, totalFootprint: 2_097_152)
            ]),
            node(4, name: "idle", footprint: 0, cpu: 0, totalFootprint: 0, totalCPU: 0),
            node(3, name: "gamma")
        ]

        XCTAssertEqual(ProcessTreeFormat.text(nodes, color: false), """
        PID  SELF  TOTAL   CPU  NAME
          1   1MB    3MB  1.5%  ├─ alpha
          2   2MB    2MB     -  │  └─ beta
          4    0B     0B  0.0%  ├─ idle
          3     -      -     -  └─ gamma
        """)
    }

    func testColorIsAppliedOnlyToTheTreeMarks() {
        let nodes = [node(7, name: "solo", footprint: 1024, cpu: 0, totalFootprint: 1024, totalCPU: 0)]
        let plain = ProcessTreeFormat.text(nodes, color: false)
        let colored = ProcessTreeFormat.text(nodes, color: true)

        XCTAssertEqual(plain, """
        PID  SELF  TOTAL   CPU  NAME
          7   1KB    1KB  0.0%  └─ solo
        """)
        XCTAssertEqual(stripANSI(colored), plain)
        XCTAssertTrue(colored.contains("\u{001B}[2m└─ "))
        XCTAssertFalse(plain.contains("\u{001B}"))
    }

    func testDepthKeepsTotalsWhileHidingDeeperLevels() {
        let roots = built([
            member(1, ppid: 0, footprint: 100),
            member(2, ppid: 1, footprint: 40),
            member(3, ppid: 2, footprint: 5)
        ])

        let viewed = ProcessTreeFormat.arrange(roots, sort: .pid, depth: 2, minimumMemory: nil)
        XCTAssertEqual(viewed.map(\.member.pid), [1])
        XCTAssertEqual(viewed[0].children.map(\.member.pid), [2])
        XCTAssertTrue(viewed[0].children[0].children.isEmpty)
        XCTAssertEqual(viewed[0].totalFootprint, 145)
        XCTAssertEqual(viewed[0].children[0].totalFootprint, 45)
    }

    func testMinMemHidesSmallSubtreesAndKeepsParentTotals() {
        let roots = built([
            member(1, ppid: 0, footprint: 100),
            member(2, ppid: 1, footprint: 50),
            member(3, ppid: 1, footprint: 10),
            member(4, ppid: 3, footprint: 1_000)
        ])

        let viewed = ProcessTreeFormat.arrange(roots, sort: .pid, depth: nil, minimumMemory: 100)
        XCTAssertEqual(viewed.map(\.member.pid), [1])
        XCTAssertEqual(viewed[0].children.map(\.member.pid), [3])
        XCTAssertEqual(viewed[0].totalFootprint, 1_160)
        XCTAssertEqual(viewed[0].children[0].totalFootprint, 1_010)
    }

    func testUnknownMemoryIsNotTreatedAsSmall() {
        let roots = built([
            member(1, ppid: 0),
            member(2, ppid: 0, footprint: 1)
        ])

        let viewed = ProcessTreeFormat.arrange(roots, sort: .pid, depth: nil, minimumMemory: 1_048_576)
        XCTAssertEqual(viewed.map(\.member.pid), [1])
    }

    func testSiblingsSortByTotalMemoryNotOwnMemory() {
        let roots = built([
            member(1, ppid: 0, name: "root", footprint: 1),
            member(2, ppid: 1, name: "own-big", footprint: 100),
            member(3, ppid: 1, name: "total-big", footprint: 10),
            member(4, ppid: 3, name: "leaf", footprint: 500)
        ])
        XCTAssertEqual(roots[0].children.map(\.member.name), ["total-big", "own-big"])

        let viewed = ProcessTreeFormat.arrange(roots, sort: .mem, depth: nil, minimumMemory: nil)
        XCTAssertEqual(viewed[0].children.map(\.member.name), ["total-big", "own-big"])
    }

    func testSiblingsSortByTotalCPU() {
        let roots = built([
            member(1, ppid: 0, cpu: 0),
            member(2, ppid: 1, name: "own-cpu", cpu: 5),
            member(3, ppid: 1, name: "total-cpu", cpu: 0.1),
            member(4, ppid: 3, cpu: 9)
        ])

        let viewed = ProcessTreeFormat.arrange(roots, sort: .cpu, depth: nil, minimumMemory: nil)
        XCTAssertEqual(viewed[0].children.map(\.member.name), ["total-cpu", "own-cpu"])
    }

    func testSiblingsSortByPID() {
        let roots = built([
            member(1, ppid: 0, footprint: 1),
            member(30, ppid: 1, footprint: 9),
            member(10, ppid: 1, footprint: 1),
            member(20, ppid: 1, footprint: 5)
        ])

        let viewed = ProcessTreeFormat.arrange(roots, sort: .pid, depth: nil, minimumMemory: nil)
        XCTAssertEqual(viewed[0].children.map(\.member.pid), [10, 20, 30])
    }

    func testPIDSelectsThatSubtree() {
        let roots = built([
            member(1, ppid: 0, name: "parent"),
            member(2, ppid: 1, name: "child"),
            member(3, ppid: 2, name: "grand")
        ])

        let selected = ProcessTreeFormat.select(roots, selector: .pid(2))
        XCTAssertEqual(selected.map(\.member.pid), [2])
        XCTAssertEqual(selected.first?.children.map(\.member.pid), [3])
        XCTAssertTrue(ProcessTreeFormat.select(roots, selector: .pid(99)).isEmpty)
    }

    func testNameMatchesDisplayNameOrExecutableButNotTheDirectory() {
        let roots = built([
            member(42, ppid: 1, name: "vite", path: "/usr/local/bin/node", subtitle: "node")
        ])

        XCTAssertEqual(ProcessTreeFormat.select(roots, selector: .name("VITE")).map(\.member.pid), [42])
        XCTAssertEqual(ProcessTreeFormat.select(roots, selector: .name("node")).map(\.member.pid), [42])
        XCTAssertTrue(ProcessTreeFormat.select(roots, selector: .name("local")).isEmpty)
        XCTAssertTrue(ProcessTreeFormat.select(roots, selector: .name("bin")).isEmpty)
    }

    func testNameMatchKeepsTheOutermostProcess() {
        let roots = built([
            member(1, ppid: 0, name: "worker"),
            member(2, ppid: 1, name: "worker helper"),
            member(3, ppid: 0, name: "other", path: "/usr/bin/worker")
        ])

        XCTAssertEqual(Set(ProcessTreeFormat.select(roots, selector: .name("worker")).map(\.member.pid)), [1, 3])
        XCTAssertEqual(ProcessTreeFormat.select(roots, selector: .name("helper")).map(\.member.pid), [2])
        XCTAssertEqual(ProcessTreeFormat.select(roots, selector: .name("helper")).first?.children, [])
    }

    func testAdapterDisplayNameIsWhatTheTreeShows() {
        let samples = [
            ProcessSample(
                pid: 42,
                ppid: 1,
                uid: 501,
                name: "node",
                path: "/usr/local/bin/node",
                footprint: 4096
            )
        ]
        let annotated = ProcessNaming.annotate(samples, cache: ProcessPresentationCache()) { _ in
            ["node", "/work/app/node_modules/.bin/vite", "dev"]
        }
        let members = ProcessGrouping.group(annotated).flatMap(\.members)
        let rendered = ProcessTreeReport.render(
            members: members,
            selector: nil,
            sort: .pid,
            depth: nil,
            minimumMemory: nil,
            json: false,
            color: false
        )

        guard case .text(let text) = rendered else {
            return XCTFail("expected text, got \(rendered)")
        }
        XCTAssertTrue(text.contains("vite"))
        XCTAssertFalse(text.contains("node_modules"))

        let matched = ProcessTreeReport.render(
            members: members,
            selector: .name("node"),
            sort: .pid,
            depth: nil,
            minimumMemory: nil,
            json: false,
            color: false
        )
        guard case .text(let matchText) = matched else {
            return XCTFail("expected the executable name to match, got \(matched)")
        }
        XCTAssertTrue(matchText.contains("vite"))

        let missing = ProcessTreeReport.render(
            members: members,
            selector: .name("local"),
            sort: .pid,
            depth: nil,
            minimumMemory: nil,
            json: false,
            color: false
        )
        XCTAssertEqual(missing, .notFound("local"))
    }

    func testJSONKeepsNullsForUnreadableValues() throws {
        let rendered = ProcessTreeReport.render(
            members: [
                member(1, ppid: 0, name: "alpha", footprint: 1_048_576, cpu: 1.5),
                member(2, ppid: 1, name: "beta", footprint: 2_097_152)
            ],
            selector: nil,
            sort: .mem,
            depth: nil,
            minimumMemory: nil,
            json: true,
            color: true
        )
        guard case .text(let text) = rendered else {
            return XCTFail("expected JSON text, got \(rendered)")
        }
        XCTAssertFalse(text.contains("\u{001B}"))
        XCTAssertFalse(text.contains("PID"))
        XCTAssertFalse(text.contains("SELF"))
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        XCTAssertEqual(object?["schema_version"] as? Int, 1)
        XCTAssertEqual(object?["ok"] as? Bool, true)
        XCTAssertEqual(object?["command"] as? String, "tree")
        let data = object?["data"] as? [String: Any]
        XCTAssertEqual(data?["sort"] as? String, "mem")
        XCTAssertEqual(data?["memoryMetric"] as? String, "phys_footprint")
        let processes = data?["processes"] as? [[String: Any]]
        XCTAssertEqual(processes?.first?["name"] as? String, "alpha")
        XCTAssertEqual(processes?.first?["pid"] as? Int, 1)
        XCTAssertNil(processes?.first?["footprint"])
        XCTAssertEqual(processes?.first?["memoryBytes"] as? Int, 1_048_576)
        XCTAssertEqual(processes?.first?["totalMemoryBytes"] as? Int, 3_145_728)
        XCTAssertEqual(processes?.first?["cpuPercent"] as? Double, 1.5)
        let children = processes?.first?["children"] as? [[String: Any]]
        XCTAssertEqual(children?.first?["name"] as? String, "beta")
        XCTAssertTrue(children?.first?["cpuPercent"] is NSNull)
        XCTAssertNil(children?.first?["totalFootprint"])
        XCTAssertEqual(children?.first?["totalMemoryBytes"] as? Int, 2_097_152)
    }

    private func built(_ members: [GroupMember]) -> [ProcessTreeNode] {
        ProcessTree.build(members, sort: MemberSort(order: .memory, ascending: false))
    }

    private func node(
        _ pid: Int32,
        name: String,
        footprint: UInt64? = nil,
        cpu: Double? = nil,
        totalFootprint: UInt64? = nil,
        totalCPU: Double? = nil,
        children: [ProcessTreeNode] = []
    ) -> ProcessTreeNode {
        ProcessTreeNode(
            member: member(pid, ppid: 0, name: name, footprint: footprint, cpu: cpu),
            children: children,
            totalFootprint: totalFootprint,
            totalCPU: totalCPU
        )
    }

    private func member(
        _ pid: Int32,
        ppid: Int32,
        name: String = "",
        path: String? = nil,
        footprint: UInt64? = nil,
        cpu: Double? = nil,
        subtitle: String? = nil
    ) -> GroupMember {
        let label = name.isEmpty ? "p\(pid)" : name
        return GroupMember(
            pid: pid,
            ppid: ppid,
            uid: 501,
            name: label,
            path: path ?? "/tmp/\(label)",
            footprint: footprint,
            cpuPercent: cpu,
            subtitle: subtitle
        )
    }

    private func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{001B}\\[[0-9;]*m", with: "", options: .regularExpression)
    }
}
