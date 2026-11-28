import XCTest
@testable import MemtreeCore

final class ProcessTreeTests: XCTestCase {
    func testParentMissingFromTheListStaysAtTheRoot() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, footprint: 10),
            member(2, ppid: 99, footprint: 20),
            member(3, ppid: 1, footprint: 5)
        ], sort: MemberSort(order: .memory, ascending: false))

        XCTAssertEqual(roots.map(\.member.pid), [2, 1])
        XCTAssertEqual(roots[1].children.map(\.member.pid), [3])
        XCTAssertTrue(roots[0].children.isEmpty)
    }

    func testMultiLevelTreeFollowsParentPID() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, name: "root"),
            member(2, ppid: 1, name: "child"),
            member(3, ppid: 2, name: "grandchild"),
            member(4, ppid: 1, name: "other")
        ], sort: MemberSort(order: .path, ascending: true))

        XCTAssertEqual(roots.map(\.member.pid), [1])
        XCTAssertEqual(Set(roots[0].children.map(\.member.pid)), [2, 4])
        let child = roots[0].children.first { $0.member.pid == 2 }
        XCTAssertEqual(child?.children.map(\.member.pid), [3])
        XCTAssertEqual(child?.children.first?.children, [])
    }

    func testCollapsedParentTotalsIncludeDescendants() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, footprint: 100, cpu: 1.5),
            member(2, ppid: 1, footprint: 40, cpu: nil),
            member(3, ppid: 2, footprint: nil, cpu: 0.5),
            member(4, ppid: 1, footprint: 10, cpu: 2)
        ], sort: MemberSort(order: .memory, ascending: false))

        let parent = roots[0]
        XCTAssertEqual(parent.totalFootprint, 150)
        XCTAssertEqual(parent.totalCPU, 4)
        XCTAssertEqual(parent.usage(includingDescendants: true), ProcessTreeUsage(footprint: 150, cpuPercent: 4))
        XCTAssertEqual(parent.usage(includingDescendants: false), ProcessTreeUsage(footprint: 100, cpuPercent: 1.5))

        let middle = parent.children.first { $0.member.pid == 2 }
        XCTAssertEqual(middle?.totalFootprint, 40)
        XCTAssertEqual(middle?.totalCPU, 0.5)
        XCTAssertEqual(middle?.usage(includingDescendants: false).cpuPercent, nil)

        let leaf = middle?.children.first
        XCTAssertEqual(leaf?.totalFootprint, nil)
        XCTAssertEqual(leaf?.totalCPU, 0.5)
        XCTAssertEqual(leaf?.usage(includingDescendants: true), ProcessTreeUsage(footprint: nil, cpuPercent: 0.5))
    }

    func testAllUnknownUsageStaysUnknown() {
        let roots = ProcessTree.build([
            member(1, ppid: 0),
            member(2, ppid: 1)
        ], sort: MemberSort(order: .memory, ascending: false))
        XCTAssertNil(roots[0].totalFootprint)
        XCTAssertNil(roots[0].totalCPU)
        XCTAssertEqual(roots[0].usage(includingDescendants: true), ProcessTreeUsage(footprint: nil, cpuPercent: nil))
    }

    func testSiblingsSortByAggregateMemoryRegardlessOfExpansion() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, name: "root", footprint: 1),
            member(2, ppid: 1, name: "own-big", footprint: 100 * 1_048_576),
            member(3, ppid: 1, name: "total-big", footprint: 10 * 1_048_576),
            member(4, ppid: 3, name: "leaf", footprint: 500 * 1_048_576)
        ], sort: MemberSort(order: .memory, ascending: false))

        XCTAssertEqual(roots[0].children.map(\.member.name), ["total-big", "own-big"])
        let parent = roots[0].children[0]
        XCTAssertEqual(
            ProcessTreeMeterFormat.memory(parent, expanded: false),
            ProcessTreeMeter(primary: "510MB", aggregate: nil)
        )
        XCTAssertEqual(
            ProcessTreeMeterFormat.memory(parent, expanded: true),
            ProcessTreeMeter(primary: "10MB", aggregate: "(510MB)")
        )
        XCTAssertEqual(
            ProcessTreeMeterFormat.memory(parent.children[0], expanded: true),
            ProcessTreeMeter(primary: "500MB", aggregate: nil)
        )
    }

    func testSiblingsSortByAggregateCPUAndPathStaysOnTheProcess() {
        let byCPU = ProcessTree.build([
            member(1, ppid: 0, cpu: 0),
            member(2, ppid: 1, name: "own-cpu", cpu: 5),
            member(3, ppid: 1, name: "total-cpu", cpu: 0.1),
            member(4, ppid: 3, cpu: 9)
        ], sort: MemberSort(order: .cpu, ascending: false))
        XCTAssertEqual(byCPU[0].children.map(\.member.name), ["total-cpu", "own-cpu"])
        XCTAssertEqual(
            ProcessTreeMeterFormat.cpu(byCPU[0].children[0], expanded: true).aggregate,
            "(9.1%)"
        )

        let byPath = ProcessTree.build([
            member(1, ppid: 0, name: "b", footprint: 1),
            member(2, ppid: 1, name: "z-small", footprint: 5),
            member(3, ppid: 1, name: "a-big", footprint: 1),
            member(4, ppid: 3, name: "child", footprint: 100)
        ], sort: MemberSort(order: .path, ascending: true))
        XCTAssertEqual(byPath[0].children.map(\.member.name), ["a-big", "z-small"])
    }

    func testSortAppliesAmongSiblingsOnly() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, name: "small-root", footprint: 5),
            member(10, ppid: 1, name: "low", footprint: 1),
            member(11, ppid: 1, name: "high", footprint: 50),
            member(2, ppid: 0, name: "big-root", footprint: 1_000)
        ], sort: MemberSort(order: .memory, ascending: false))

        XCTAssertEqual(roots.map(\.member.pid), [2, 1])
        XCTAssertEqual(roots[1].children.map(\.member.pid), [11, 10])
    }

    func testCycleBecomesAFiniteTree() {
        let roots = ProcessTree.build([
            member(1, ppid: 2, footprint: 10),
            member(2, ppid: 1, footprint: 20)
        ], sort: MemberSort(order: .memory, ascending: false))

        XCTAssertEqual(Set(flatPIDs(roots)), [1, 2])
        XCTAssertEqual(roots.map(\.member.pid), [1])
        XCTAssertEqual(roots[0].children.map(\.member.pid), [2])
        XCTAssertEqual(roots[0].totalFootprint, 30)
        XCTAssertTrue(roots[0].children[0].children.isEmpty)
    }

    func testSelfParentAndDuplicatePID() {
        let roots = ProcessTree.build([
            member(5, ppid: 5, name: "self", footprint: 1),
            member(5, ppid: 1, name: "duplicate", footprint: 9)
        ], sort: MemberSort(order: .memory, ascending: false))
        XCTAssertEqual(roots.map(\.member.pid), [5])
        XCTAssertEqual(roots[0].member.name, "self")
        XCTAssertEqual(roots[0].totalFootprint, 1)
    }

    func testGroupedMembersKeepParentPID() {
        let groups = ProcessGrouping.group([
            ProcessSample(pid: 4, ppid: 9, uid: 1, name: "helper", path: "/tmp/helper", footprint: 3)
        ])
        XCTAssertEqual(groups.first?.members.first?.ppid, 9)
    }

    func testProcessListKeepsPathAndArgumentsOutOfTheColumns() {
        XCTAssertEqual(
            ProcessListColumns.identifiers,
            ["name", "pid", "user", "memory", "cpu", "elapsed"]
        )
        XCTAssertFalse(ProcessListColumns.identifiers.contains("path"))
        XCTAssertFalse(ProcessListColumns.identifiers.contains("args"))
    }

    func testDefaultExpansionShowsTwoLevels() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, name: "root"),
            member(2, ppid: 1, name: "child"),
            member(3, ppid: 2, name: "grandchild")
        ], sort: MemberSort(order: .memory, ascending: false))

        XCTAssertEqual(ProcessTree.initiallyExpanded(roots), [1])
        XCTAssertEqual(ProcessTree.expandablePIDs(roots), [1, 2])
    }

    func testSearchKeepsMatchesAndTheirAncestors() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, name: "root"),
            member(2, ppid: 1, name: "vite"),
            member(3, ppid: 2, name: "worker"),
            member(4, ppid: 1, name: "other"),
            member(5, ppid: 0, name: "unrelated")
        ], sort: MemberSort(order: .memory, ascending: false))

        let filtered = ProcessTreeFilter.keepingMatches(roots, query: "worker")
        XCTAssertEqual(filtered.map(\.member.pid), [1])
        XCTAssertEqual(filtered[0].children.map(\.member.pid), [2])
        XCTAssertEqual(filtered[0].children[0].children.map(\.member.pid), [3])
        XCTAssertTrue(ProcessTreeFilter.keepingMatches(roots, query: "   ").count == roots.count)
        XCTAssertEqual(ProcessTree.expandablePIDs(filtered), [1, 2])
    }

    func testAncestorPIDsExpandTheChainToAProcess() {
        let roots = ProcessTree.build([
            member(1, ppid: 0, name: "launchd"),
            member(2, ppid: 1, name: "node"),
            member(3, ppid: 2, name: "worker")
        ], sort: MemberSort(order: .memory, ascending: false))
        XCTAssertEqual(ProcessTree.ancestorPIDs(of: 3, in: roots), [1, 2])
        XCTAssertEqual(ProcessTree.ancestorPIDs(of: 1, in: roots), [])
        XCTAssertNil(ProcessTree.ancestorPIDs(of: 9, in: roots))
    }

    func testTreeLinkKeepsTheFullListAndSelectsAKnownPID() {
        let known: Set<Int32> = [1, 2, 3]
        XCTAssertEqual(ProcessListLink.target(pid: nil, knownPIDs: known).selectPID, nil)
        XCTAssertEqual(ProcessListLink.target(pid: 3, knownPIDs: known).selectPID, 3)
        XCTAssertEqual(ProcessListLink.target(pid: 9, knownPIDs: known).selectPID, nil)
    }

    private func member(
        _ pid: Int32,
        ppid: Int32,
        name: String = "",
        footprint: UInt64? = nil,
        cpu: Double? = nil
    ) -> GroupMember {
        GroupMember(
            pid: pid,
            ppid: ppid,
            uid: 501,
            name: name.isEmpty ? "p\(pid)" : name,
            path: "/tmp/\(name.isEmpty ? "p\(pid)" : name)",
            footprint: footprint,
            cpuPercent: cpu
        )
    }

    private func flatPIDs(_ nodes: [ProcessTreeNode]) -> [Int32] {
        nodes.flatMap { [$0.member.pid] + flatPIDs($0.children) }
    }
}
