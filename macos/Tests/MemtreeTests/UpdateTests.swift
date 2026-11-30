import XCTest
@testable import MemtreeCore

final class SemanticVersionTests: XCTestCase {
    func testParsesPlainAndPrefixed() {
        XCTAssertEqual(SemanticVersion("0.1.0")?.parts, [0, 1, 0])
        XCTAssertEqual(SemanticVersion("v1.12.3")?.parts, [1, 12, 3])
        XCTAssertEqual(SemanticVersion(" V2.0 ")?.parts, [2, 0])
        XCTAssertEqual(SemanticVersion("1.2.3-beta.1")?.parts, [1, 2, 3])
    }

    func testRejectsGarbage() {
        for text in ["", "v", "abc", "1..2", "1.a", "1.2.3.4.5", "unknown", "-1.0"] {
            XCTAssertNil(SemanticVersion(text), text)
        }
    }

    func testOrderingIsNumeric() {
        XCTAssertTrue(SemanticVersion("0.9.0")! < SemanticVersion("0.10.0")!)
        XCTAssertTrue(SemanticVersion("1.0")! == SemanticVersion("1.0.0")!)
        XCTAssertFalse(SemanticVersion("1.0.1")! < SemanticVersion("1.0.0")!)
    }
}

final class UpdateCheckTests: XCTestCase {
    private func reply(_ status: Int, _ json: String = "") -> Result<UpdateResponse, Error> {
        .success(UpdateResponse(status: status, body: Data(json.utf8)))
    }

    func testNewerReleaseIsAvailable() {
        let json = #"{"tag_name":"v0.2.0","html_url":"https://github.com/alexkme/memtree/releases/tag/v0.2.0"}"#
        let status = UpdateChecker.evaluate(current: "0.1.0", response: reply(200, json))
        XCTAssertEqual(
            status,
            .available(latest: "0.2.0", url: URL(string: "https://github.com/alexkme/memtree/releases/tag/v0.2.0")!)
        )
    }

    func testSameOrOlderReleaseIsUpToDate() {
        let json = #"{"tag_name":"v0.1.0"}"#
        XCTAssertEqual(UpdateChecker.evaluate(current: "0.1.0", response: reply(200, json)), .upToDate(latest: "0.1.0"))
        XCTAssertEqual(UpdateChecker.evaluate(current: "0.3.0", response: reply(200, json)), .upToDate(latest: "0.1.0"))
    }

    func testUntrustedLinkFallsBackToReleasesPage() {
        let json = #"{"tag_name":"v9.0.0","html_url":"https://evil.example/memtree"}"#
        let status = UpdateChecker.evaluate(current: "0.1.0", response: reply(200, json))
        XCTAssertEqual(status, .available(latest: "9.0.0", url: UpdateConfig.releasesPage))
    }

    func testNoReleaseIsNotAnError() {
        XCTAssertEqual(UpdateChecker.evaluate(current: "0.1.0", response: reply(404, #"{"message":"Not Found"}"#)), .noRelease)
    }

    func testFailures() {
        guard case .failed = UpdateChecker.evaluate(current: "0.1.0", response: reply(403)) else { return XCTFail("403") }
        guard case .failed = UpdateChecker.evaluate(current: "0.1.0", response: reply(429)) else { return XCTFail("429") }
        guard case .failed = UpdateChecker.evaluate(current: "0.1.0", response: reply(500)) else { return XCTFail("500") }
        guard case .failed = UpdateChecker.evaluate(current: "0.1.0", response: reply(200, "not json")) else { return XCTFail("json") }
        guard case .failed = UpdateChecker.evaluate(current: "0.1.0", response: reply(200, #"{"tag_name":"nightly"}"#)) else { return XCTFail("tag") }
        guard case .failed = UpdateChecker.evaluate(current: "0.1.0", response: .failure(URLError(.notConnectedToInternet))) else { return XCTFail("offline") }
    }

    func testUnknownInstalledVersionFails() {
        guard case .failed = UpdateChecker.evaluate(current: AppVersion.unknown, response: reply(200, #"{"tag_name":"v1.0.0"}"#)) else {
            return XCTFail("unknown")
        }
    }

    func testEndpointOverride() {
        XCTAssertEqual(UpdateChecker.endpoint(environment: [:]), UpdateConfig.latestReleaseAPI)
        XCTAssertEqual(
            UpdateChecker.endpoint(environment: [UpdateConfig.endpointEnvironmentKey: "file:///tmp/x.json"]),
            URL(string: "file:///tmp/x.json")
        )
    }

    func testInstallSourceDetection() {
        XCTAssertEqual(InstallSource.detect(executablePath: "/opt/homebrew/Cellar/memtree/0.1.0/Memtree.app/Contents/MacOS/memtree"), .homebrew)
        XCTAssertEqual(InstallSource.detect(executablePath: "/Applications/Memtree.app/Contents/MacOS/memtree"), .other)
    }

    func testAppVersionReadsPlistValues() {
        let info: [String: Any] = ["CFBundleShortVersionString": " 1.2.3 ", "CFBundleVersion": ""]
        XCTAssertEqual(AppVersion.value(for: "CFBundleShortVersionString", in: info), "1.2.3")
        XCTAssertNil(AppVersion.value(for: "CFBundleVersion", in: info))
        XCTAssertNil(AppVersion.value(for: "CFBundleShortVersionString", in: nil))
        XCTAssertEqual(AppVersion.display(version: "1.2.3", build: "7"), "1.2.3 (7)")
    }

    /// Support/Info.plist is the single source of the version.
    func testInfoPlistHoldsAReleaseVersionAndBuildNumber() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Support/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let version = try XCTUnwrap(plist["CFBundleShortVersionString"] as? String)
        let build = try XCTUnwrap(plist["CFBundleVersion"] as? String)
        XCTAssertEqual(SemanticVersion(version)?.parts.count, 3, "CFBundleShortVersionString must be X.Y.Z")
        XCTAssertFalse(version.contains("-") || version.contains("+") || version.hasPrefix("v"))
        XCTAssertNotNil(Int(build), "CFBundleVersion must be an integer build number")
    }
}

final class UpdateStateTests: XCTestCase {
    private func makeState() -> UpdateState {
        let defaults = UserDefaults(suiteName: "memtree.updatetests.\(UUID().uuidString)")!
        return UpdateState(defaults: defaults)
    }

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testFirstCheckIsDueNow() {
        XCTAssertEqual(makeState().nextCheck(now: t0), t0)
    }

    func testSuccessWaitsADay() {
        let state = makeState()
        state.record(.upToDate(latest: "0.1.0"), at: t0)
        XCTAssertEqual(state.nextCheck(now: t0.addingTimeInterval(60)), t0.addingTimeInterval(UpdateConfig.interval))
    }

    func testFailureRetriesSoonerThanADay() {
        let state = makeState()
        state.record(.failed("offline"), at: t0)
        XCTAssertNil(state.lastCheck)
        XCTAssertEqual(state.nextCheck(now: t0), t0.addingTimeInterval(UpdateConfig.retryInterval))
    }

    func testClockMovingBackwardDoesNotBlockChecks() {
        let state = makeState()
        state.record(.upToDate(latest: "0.1.0"), at: t0.addingTimeInterval(10 * 86_400))
        XCTAssertEqual(state.nextCheck(now: t0), t0)
    }

    func testPendingUpdateSurvivesUntilInstalled() {
        let state = makeState()
        let url = URL(string: "https://github.com/alexkme/memtree/releases/tag/v0.2.0")!
        state.record(.available(latest: "0.2.0", url: url), at: t0)
        XCTAssertEqual(state.pending(current: "0.1.0")?.version, "0.2.0")
        XCTAssertEqual(state.pending(current: "0.1.0")?.url, url)
        XCTAssertNil(state.pending(current: "0.2.0"))
        state.record(.failed("offline"), at: t0.addingTimeInterval(3600))
        XCTAssertNotNil(state.pending(current: "0.1.0"))
        state.record(.noRelease, at: t0.addingTimeInterval(7200))
        XCTAssertNil(state.pending(current: "0.1.0"))
    }
}

final class UpdateCLITests: XCTestCase {
    private func fetch(_ status: Int, _ json: String) -> UpdateFetch {
        { _ in .success(UpdateResponse(status: status, body: Data(json.utf8))) }
    }

    func testParserKnowsVersionAndUpdateCheck() throws {
        XCTAssertEqual(try CLIParser.parse(["memtree", "--version"]).command, .version)
        XCTAssertEqual(try CLIParser.parse(["memtree", "-V"]).command, .version)
        XCTAssertEqual(try CLIParser.parse(["memtree", "version"]).command, .version)
        XCTAssertEqual(try CLIParser.parse(["memtree", "update-check"]).command, .updateCheck)
        let json = try CLIParser.parse(["memtree", "--json", "update-check"])
        XCTAssertTrue(json.json)
        XCTAssertFalse(CLIParser.isGUILaunch(["memtree", "--version"]))
        XCTAssertTrue(CLIHelp.text.contains("--version"))
        XCTAssertTrue(CLIHelp.text.contains("update-check"))
    }

    func testVersionOutput() throws {
        let text = CLIRunner.execute(CLIInvocation(json: false, command: .version), version: "0.1.0", build: "3")
        XCTAssertEqual(text.stdout, "memtree 0.1.0 (3)\n")
        XCTAssertEqual(text.code, 0)
        let json = CLIRunner.execute(CLIInvocation(json: true, command: .version), version: "0.1.0", build: "3")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(object["ok"] as? Bool, true)
        XCTAssertEqual(object["command"] as? String, "version")
        XCTAssertEqual(object["schema_version"] as? Int, 1)
        XCTAssertEqual(object["tool_version"] as? String, "0.1.0")
        XCTAssertEqual(object["platform"] as? String, "macos")
        let data = try XCTUnwrap(object["data"] as? [String: Any])
        XCTAssertEqual(data["version"] as? String, "0.1.0")
        XCTAssertEqual(data["build"] as? String, "3")
    }

    func testNoReleaseIsClean() {
        let result = CLIRunner.execute(
            CLIInvocation(json: false, command: .updateCheck),
            version: "0.1.0", installSource: .other, updateFetch: fetch(404, #"{"message":"Not Found"}"#)
        )
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.stderr, "")
        XCTAssertTrue(result.stdout.contains("No release has been published yet"))
    }

    func testUpToDate() {
        let result = CLIRunner.execute(
            CLIInvocation(json: false, command: .updateCheck),
            version: "0.1.0", installSource: .other, updateFetch: fetch(200, #"{"tag_name":"v0.1.0"}"#)
        )
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.stdout, "memtree 0.1.0 is up to date.\n")
    }

    func testUpdateAvailableMentionsBrewForHomebrew() {
        let json = #"{"tag_name":"v0.2.0","html_url":"https://github.com/alexkme/memtree/releases/tag/v0.2.0"}"#
        let brew = CLIRunner.execute(
            CLIInvocation(json: false, command: .updateCheck),
            version: "0.1.0", installSource: .homebrew, updateFetch: fetch(200, json)
        )
        XCTAssertEqual(brew.code, 1)
        XCTAssertTrue(brew.stdout.contains("Update available: 0.2.0 (installed 0.1.0)"))
        XCTAssertTrue(brew.stdout.contains(UpdateConfig.brewUpgradeCommand))
        let other = CLIRunner.execute(
            CLIInvocation(json: false, command: .updateCheck),
            version: "0.1.0", installSource: .other, updateFetch: fetch(200, json)
        )
        XCTAssertFalse(other.stdout.contains("brew upgrade"))
        XCTAssertTrue(other.stdout.contains("Memtree.app.zip"))
    }

    func testFailureGoesToStderrWithExit3() {
        let result = CLIRunner.execute(
            CLIInvocation(json: false, command: .updateCheck),
            version: "0.1.0", installSource: .other, updateFetch: { _ in .failure(URLError(.notConnectedToInternet)) }
        )
        XCTAssertEqual(result.code, 3)
        XCTAssertEqual(result.stdout, "")
        XCTAssertTrue(result.stderr.hasPrefix("Couldn't check for updates:"))
    }

    func testJSONStatuses() throws {
        func run(_ status: Int, _ body: String) throws -> (code: Int32, object: [String: Any]) {
            let result = CLIRunner.execute(
                CLIInvocation(json: true, command: .updateCheck),
                version: "0.1.0", installSource: .homebrew, updateFetch: fetch(status, body)
            )
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
            return (result.code, object)
        }
        let missing = try run(404, "")
        XCTAssertEqual(missing.code, 0)
        XCTAssertEqual(missing.object["ok"] as? Bool, true)
        XCTAssertEqual((missing.object["data"] as? [String: Any])?["status"] as? String, "no_release")
        let current = try run(200, #"{"tag_name":"v0.1.0"}"#)
        XCTAssertEqual(current.code, 0)
        XCTAssertEqual((current.object["data"] as? [String: Any])?["status"] as? String, "up_to_date")
        let available = try run(200, #"{"tag_name":"v0.2.0"}"#)
        XCTAssertEqual(available.code, 1)
        XCTAssertEqual(available.object["ok"] as? Bool, true)
        let availableData = try XCTUnwrap(available.object["data"] as? [String: Any])
        XCTAssertEqual(availableData["status"] as? String, "update_available")
        XCTAssertEqual(availableData["upgrade"] as? String, UpdateConfig.brewUpgradeCommand)
        let failed = try run(500, "")
        XCTAssertEqual(failed.code, 3)
        XCTAssertEqual(failed.object["ok"] as? Bool, false)
        XCTAssertNil(failed.object["data"])
        XCTAssertEqual((failed.object["error"] as? [String: Any])?["code"] as? String, "network")
    }

    func testSettingsKeepUpdateToggle() {
        let defaults = UserDefaults(suiteName: "memtree.updatesettings.\(UUID().uuidString)")!
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.load().checkForUpdates)
        store.save(AppSettings(showCPU: false, refreshSeconds: 8, checkForUpdates: false))
        XCTAssertFalse(store.load().checkForUpdates)
    }
}
