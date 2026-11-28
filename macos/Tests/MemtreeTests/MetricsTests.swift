import XCTest
@testable import MemtreeCore

final class MemoryMathTests: XCTestCase {
    func testUsedMemoryIsAppPlusWiredPlusCompressed() {
        let components = MemoryMath.components(
            internalPages: 1_000,
            purgeablePages: 100,
            wirePages: 200,
            compressorPages: 50,
            pageSize: 16_384
        )
        XCTAssertEqual(components.appBytes, 900 * 16_384)
        XCTAssertEqual(components.wiredBytes, 200 * 16_384)
        XCTAssertEqual(components.compressedBytes, 50 * 16_384)
        XCTAssertEqual(components.usedBytes, 1_150 * 16_384)
    }

    func testPurgeableCannotExceedInternal() {
        let components = MemoryMath.components(
            internalPages: 10,
            purgeablePages: 40,
            wirePages: 1,
            compressorPages: 1,
            pageSize: 16_384
        )
        XCTAssertEqual(components.appBytes, 0)
    }

    func testPercentRoundsHalfAwayFromZero() {
        XCTAssertEqual(MemoryMath.percent(used: 62, total: 100), 62)
        XCTAssertEqual(MemoryMath.percent(used: 5, total: 1_000), 1)
        XCTAssertEqual(MemoryMath.percent(used: 4, total: 1_000), 0)
        XCTAssertEqual(MemoryMath.percent(used: 0, total: 0), 0)
        XCTAssertEqual(MemoryMath.percent(used: 200, total: 100), 100)
    }

    func testCPUPercentUsesAllCores() {
        let previous = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let current = CPUTicks(user: 10, system: 5, idle: 85, nice: 0)
        let percent = current.percent(since: previous)
        XCTAssertEqual(percent ?? -1, 15, accuracy: 0.001)
        XCTAssertNil(current.percent(since: current))
    }
}

final class ByteFormatTests: XCTestCase {
    func testMatchesActivityMonitorScale() {
        XCTAssertEqual(ByteFormat.string(64 * 1_073_741_824), "64GB")
        XCTAssertEqual(ByteFormat.string(UInt64(6.1 * 1_073_741_824)), "6.1GB")
        XCTAssertEqual(ByteFormat.string(512 * 1_048_576), "512MB")
        XCTAssertEqual(ByteFormat.string(0), "0B")
    }

    func testParsesABinarySize() {
        XCTAssertEqual(ByteFormat.parse("50M"), 50 * 1024 * 1024)
        XCTAssertEqual(ByteFormat.parse("50mb"), 50 * 1024 * 1024)
        XCTAssertEqual(ByteFormat.parse("2G"), 2 * 1024 * 1024 * 1024)
        XCTAssertEqual(ByteFormat.parse("1.5K"), 1536)
        XCTAssertEqual(ByteFormat.parse("0B"), 0)
        XCTAssertNil(ByteFormat.parse("50X"))
        XCTAssertNil(ByteFormat.parse("M"))
    }
}

final class RingBufferTests: XCTestCase {
    func testDropsOldestWhenFull() {
        var ring = RingBuffer<Int>(capacity: 3)
        ring.append(1)
        ring.append(2)
        ring.append(3)
        ring.append(4)
        XCTAssertEqual(ring.elements, [2, 3, 4])
        XCTAssertEqual(ring.count, 3)
    }
}

final class HistoryStoreTests: XCTestCase {
    private func sample(_ seconds: TimeInterval, used: UInt64, cpu: Double? = nil, pressure: MemoryPressure = .normal) -> HistorySample {
        HistorySample(
            timestamp: Date(timeIntervalSince1970: seconds),
            usedBytes: used,
            totalBytes: 100,
            swapUsed: used / 2,
            swapTotal: 10,
            cpuPercent: cpu,
            pressure: pressure
        )
    }

    func testOneMinuteRingKeepsTwentyFourHours() {
        let store = HistoryStore(directory: nil)
        for index in 0..<1441 {
            store.record(sample(Double(index) * 60, used: UInt64(index)), minimumInterval: 0)
        }
        let samples = store.samples(bucket: .oneMinute)
        XCTAssertEqual(samples.count, 1440)
        XCTAssertEqual(samples.first?.usedBytes, 1)
        XCTAssertEqual(samples.last?.usedBytes, 1440)
    }

    func testFiveMinuteAverage() {
        let store = HistoryStore(directory: nil)
        for index in 0..<5 {
            store.record(
                sample(Double(index) * 60, used: UInt64((index + 1) * 10), cpu: Double(index), pressure: index == 3 ? .warning : .normal),
                minimumInterval: 0
            )
        }
        let five = store.samples(bucket: .fiveMinute)
        XCTAssertEqual(five.count, 1)
        XCTAssertEqual(five[0].usedBytes, 30)
        XCTAssertEqual(five[0].pressure, .warning)
        XCTAssertEqual(five[0].cpuPercent ?? -1, 2, accuracy: 0.001)
        XCTAssertEqual(store.samples(bucket: .oneMinute).count, 5)
    }

    func testSleepGapDoesNotBlendFiveMinuteWindow() {
        let store = HistoryStore(directory: nil)
        store.record(sample(0, used: 10), minimumInterval: 0)
        store.record(sample(60, used: 10), minimumInterval: 0)
        store.record(sample(60 * 30, used: 99), minimumInterval: 0)
        XCTAssertEqual(store.samples(bucket: .fiveMinute).count, 0)
        for index in 1..<5 {
            store.record(sample(60 * 30 + Double(index) * 60, used: 99), minimumInterval: 0)
        }
        let five = store.samples(bucket: .fiveMinute)
        XCTAssertEqual(five.count, 1)
        XCTAssertEqual(five[0].usedBytes, 99)
    }

    func testMinimumIntervalSkipsBurst() {
        let store = HistoryStore(directory: nil)
        store.record(sample(0, used: 1), minimumInterval: 45)
        store.record(sample(10, used: 9), minimumInterval: 45)
        XCTAssertEqual(store.samples(bucket: .oneMinute).map(\.usedBytes), [1])
    }

    func testDiskRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = HistoryStore(directory: directory)
        store.record(sample(1_700_000_000, used: 42, cpu: 13.2, pressure: .urgent), minimumInterval: 0)
        let loaded = HistoryStore(directory: directory)
        let samples = loaded.samples(bucket: .oneMinute)
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].usedBytes, 42)
        XCTAssertEqual(samples[0].pressure, .urgent)
        XCTAssertEqual(samples[0].cpuPercent ?? -1, 13.2, accuracy: 0.02)
        try? FileManager.default.removeItem(at: directory)
    }
}

final class SettingsStoreTests: XCTestCase {
    func testRejectsUnknownInterval() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = SettingsStore(defaults: defaults)
        store.save(AppSettings(showCPU: true, refreshSeconds: 3))
        let loaded = store.load()
        XCTAssertTrue(loaded.showCPU)
        XCTAssertEqual(loaded.refreshSeconds, 8)
        XCTAssertEqual(loaded.areaExponent, TreemapScale.exponent, accuracy: 0.001)
    }

    func testAreaExponentStaysInsideTheSliderRange() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = SettingsStore(defaults: defaults)
        store.save(AppSettings(showCPU: false, refreshSeconds: 8, areaExponent: 0.75))
        XCTAssertEqual(store.load().areaExponent, 0.75, accuracy: 0.001)
        store.save(AppSettings(showCPU: false, refreshSeconds: 8, areaExponent: 0.1))
        XCTAssertEqual(store.load().areaExponent, TreemapScale.minimumExponent, accuracy: 0.001)
    }

    func testMenuIconChoiceIsRememberedAndUnknownIconsFallBack() {
        XCTAssertEqual(MenuIcons.resolved("nope").id, MenuIcons.defaultID)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = SettingsStore(defaults: defaults)
        store.save(AppSettings(showCPU: true, refreshSeconds: 5, showMenuIcon: false, menuIcon: "leaf"))
        let loaded = store.load()
        XCTAssertFalse(loaded.showMenuIcon)
        XCTAssertEqual(loaded.menuIcon, "leaf")
        XCTAssertTrue(loaded.showCPU)
        XCTAssertEqual(loaded.refreshSeconds, 5)
        store.save(AppSettings(showCPU: false, refreshSeconds: 8, menuIcon: "missing"))
        XCTAssertEqual(store.load().menuIcon, MenuIcons.defaultID)
    }
}

final class FormatTests: XCTestCase {
    func testMenuTitleStacksMemoryOverCPUWithoutPercent() {
        XCTAssertEqual(StatusFormat.menuTitle(percent: 62, cpu: 13.4, showCPU: false), "62")
        XCTAssertEqual(StatusFormat.menuTitle(percent: 62, cpu: 13.4, showCPU: true), "62\n13")
        XCTAssertEqual(StatusFormat.menuTitle(percent: 62, cpu: nil, showCPU: true), "62\n–")
    }

    func testTooltipIncludesComponentsWithoutProcesses() {
        let snapshot = HostSnapshot(
            capturedAt: Date(timeIntervalSince1970: 0),
            appBytes: 30 * 1_073_741_824,
            wiredBytes: 4 * 1_073_741_824,
            compressedBytes: 4 * 1_073_741_824,
            usedBytes: 38 * 1_073_741_824,
            totalBytes: 64 * 1_073_741_824,
            percent: 59,
            pressure: .normal,
            swapUsedBytes: UInt64(9.2 * 1_073_741_824),
            swapTotalBytes: 10 * 1_073_741_824,
            cpuPercent: 13
        )
        let text = StatusFormat.tooltip(snapshot)
        XCTAssertTrue(text.contains("Used"))
        XCTAssertTrue(text.contains("Pressure Normal"))
        XCTAssertTrue(text.contains("Swap"))
        XCTAssertTrue(text.contains("CPU 13%"))
        XCTAssertFalse(text.contains("PID"))
    }

    func testEmptyHistoryMessage() {
        let text = HistoryFormat.text(samples: [], bucket: .oneMinute)
        XCTAssertTrue(text.contains("No history yet"))
    }
}

final class HostSamplerTests: XCTestCase {
    func testLiveMemoryIsWithinPhysicalRange() {
        let reading = HostSampler.memoryReading()
        XCTAssertNotNil(reading)
        guard let reading else { return }
        XCTAssertGreaterThan(reading.totalBytes, 0)
        XCTAssertGreaterThan(reading.components.usedBytes, 0)
        XCTAssertLessThanOrEqual(reading.components.usedBytes, reading.totalBytes)
        XCTAssertGreaterThan(reading.components.wiredBytes, 0)
    }

    func testLiveSwapAndPressureRead() {
        XCTAssertNotNil(HostSampler.swapUsage())
        _ = HostSampler.pressure()
        XCTAssertNotNil(HostSampler.cpuTicks())
        XCTAssertGreaterThan(HostSampler.logicalCPUCount(), 0)
    }
}
