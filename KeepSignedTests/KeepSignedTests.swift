import Observation
import XCTest
@testable import KeepSigned

final class ValidatorTests: XCTestCase {
    private var projectURL: URL!

    override func setUpWithError() throws {
        projectURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rb-\(UUID().uuidString)/Demo.xcodeproj").standardizedFileURL
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: projectURL.deletingLastPathComponent())
    }

    private func target(scheme: String = "Demo", device: String = "00008101-000A1B2C3D4E001F",
                        path: String? = nil) -> ResignTarget {
        ResignTarget(name: "Demo", projectPath: path ?? projectURL.path, scheme: scheme, deviceID: device)
    }

    func testValidTargetPasses() throws {
        XCTAssertNoThrow(try Validator.validate(target()))
    }

    func testRejectsOptionInjectionInScheme() {
        XCTAssertThrowsError(try Validator.validate(target(scheme: "-exportArchive"))) {
            XCTAssertEqual($0 as? ValidationError, .scheme)
        }
        XCTAssertThrowsError(try Validator.validate(target(scheme: "Demo;rm -rf ~")))
    }

    func testRejectsBadDeviceID() {
        XCTAssertThrowsError(try Validator.validate(target(device: "--device")))
        XCTAssertThrowsError(try Validator.validate(target(device: "abc")))
        XCTAssertThrowsError(try Validator.validate(target(device: "0000 8101")))
    }

    func testRejectsBadProjectPaths() {
        XCTAssertThrowsError(try Validator.validate(target(path: "relative/Demo.xcodeproj")))
        XCTAssertThrowsError(try Validator.validate(target(path: "/nonexistent/Demo.xcodeproj")))
        let traversal = projectURL.deletingLastPathComponent().path + "/../x/../" + projectURL.lastPathComponent
        XCTAssertThrowsError(try Validator.validate(target(path: traversal)))
        let notProject = projectURL.deletingLastPathComponent().path
        XCTAssertThrowsError(try Validator.validate(target(path: notProject)))
    }

    func testTrailingNewlineIsRejected() {
        XCTAssertFalse(Validator.isValidTeamID("ABCDE12345\n"))
        XCTAssertTrue(Validator.isValidTeamID("ABCDE12345"))
        XCTAssertThrowsError(try Validator.validate(target(scheme: "Demo\n")))
    }

    func testNeedsRenewal() {
        let now = Date()
        var t = target()
        XCTAssertFalse(t.needsRenewal(now: now), "unknown expiry never auto-renews")
        t.expiresAt = now.addingTimeInterval(72 * 3600)
        XCTAssertFalse(t.needsRenewal(now: now))
        t.expiresAt = now.addingTimeInterval(47 * 3600)
        XCTAssertTrue(t.needsRenewal(now: now))
        t.autoRenew = false
        XCTAssertFalse(t.needsRenewal(now: now))
    }
}

final class ParsingTests: XCTestCase {
    func testProfileExpiration() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["ExpirationDate": date, "Name": "iOS Team Provisioning Profile"],
            format: .xml, options: 0)
        XCTAssertEqual(try ProvisioningProfile.expiration(fromPlist: plist), date)
    }

    func testProfileWithoutExpirationThrows() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Name": "x"], format: .xml, options: 0)
        XCTAssertThrowsError(try ProvisioningProfile.expiration(fromPlist: plist))
    }

    func testDeviceListKeepsOnlyPhysicalIOS() throws {
        let json = """
        {"result":{"devices":[
          {"hardwareProperties":{"udid":"00008101-000A1B2C3D4E001F","platform":"iOS","productType":"iPhone14,2"},
           "deviceProperties":{"name":"Test Phone"}},
          {"hardwareProperties":{"udid":"00000000-0000-4000-8000-000000000001","platform":"iOS","reality":"simulated"},
           "deviceProperties":{"name":"Sim"}},
          {"hardwareProperties":{"udid":"0000-MAC-0001","platform":"macOS"},"deviceProperties":{"name":"Mac"}},
          {"hardwareProperties":{"udid":"--evil","platform":"iOS"},"deviceProperties":{"name":"Bad"}}
        ]}}
        """
        let devices = try Devices.parse(Data(json.utf8))
        XCTAssertEqual(devices.map(\.name), ["Test Phone"])
    }

    func testDeviceOrdering() throws {
        let json = """
        {"result":{"devices":[
          {"hardwareProperties":{"udid":"00008101-000000000000AAAA","platform":"iOS","deviceType":"iPad"},
           "deviceProperties":{"name":"Offline Tablet"},"connectionProperties":{"tunnelState":"unavailable"}},
          {"hardwareProperties":{"udid":"00008101-000000000000CCCC","platform":"iOS","deviceType":"iPad"},
           "deviceProperties":{"name":"Nearby Tablet"},"connectionProperties":{"tunnelState":"disconnected"}},
          {"hardwareProperties":{"udid":"00008110-000000000000BBBB","platform":"iOS","deviceType":"iPhone"},
           "deviceProperties":{"name":"Nearby Phone"},"connectionProperties":{"tunnelState":"disconnected"}},
          {"hardwareProperties":{"udid":"00008110-000000000000DDDD","platform":"iOS","deviceType":"iPad"},
           "deviceProperties":{"name":"Connected Tablet"},"connectionProperties":{"tunnelState":"connected"}}
        ]}}
        """
        let devices = try Devices.parse(Data(json.utf8))
        XCTAssertEqual(devices.map(\.name), ["Connected Tablet", "Nearby Phone", "Nearby Tablet", "Offline Tablet"])
        XCTAssertEqual(devices.map(\.link), [.connected, .nearby, .nearby, .offline])
    }

    func testRemainingFormat() {
        XCTAssertEqual(Format.remaining(nil), "未知")
        XCTAssertEqual(Format.remaining(-1), "已過期")
        XCTAssertEqual(Format.remaining(1800), "剩不到 1 時")
        XCTAssertEqual(Format.remaining(5 * 3600 + 10), "剩 5 時")
        XCTAssertEqual(Format.remaining(50 * 3600), "剩 2 天 2 時")
    }

    func testBuildFailureReasons() {
        XCTAssertTrue(ResignService.buildFailureReason("error: No Accounts").contains("Apple ID"))
        XCTAssertEqual(ResignService.buildFailureReason("random"), "編譯失敗，詳見紀錄檔")
    }
}

final class ProfileCacheTests: XCTestCase {
    private var root: URL!
    private var profiles: URL!
    private var cache: ProfileCache!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rb-pc-\(UUID().uuidString)")
        profiles = root.appendingPathComponent("Profiles")
        try FileManager.default.createDirectory(at: profiles, withIntermediateDirectories: true)
        // Tests write plain plists, so "decoding" is just reading the file.
        cache = ProfileCache(profileDirs: [profiles], backupRoot: root.appendingPathComponent("Backup"),
                             decode: { try Data(contentsOf: $0) })
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func writeProfile(_ name: String, appID: String) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["Entitlements": ["application-identifier": appID]], format: .xml, options: 0)
        try data.write(to: profiles.appendingPathComponent(name))
    }

    private func remaining() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: profiles.path)) ?? []).sorted()
    }

    func testMovesOnlyMatchingProfiles() async throws {
        try writeProfile("a.mobileprovision", appID: "ABCDE12345.dev.example.sample")
        try writeProfile("b.mobileprovision", appID: "ABCDE12345.dev.example.sample.widget")
        try writeProfile("c.mobileprovision", appID: "ABCDE12345.*")
        try writeProfile("d.txt", appID: "ABCDE12345.dev.example.sample")

        let moves = try await cache.moveAside(bundleID: "dev.example.sample")
        XCTAssertEqual(moves.count, 1)
        XCTAssertEqual(remaining(), ["b.mobileprovision", "c.mobileprovision", "d.txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: moves[0].backup.path))
    }

    func testRestorePutsProfilesBack() async throws {
        try writeProfile("a.mobileprovision", appID: "ABCDE12345.dev.example.sample")
        let moves = try await cache.moveAside(bundleID: "dev.example.sample")
        cache.restore(moves)
        XCTAssertEqual(remaining(), ["a.mobileprovision"])
    }

    func testNoMatchMovesNothing() async throws {
        try writeProfile("a.mobileprovision", appID: "ABCDE12345.dev.other.app")
        let moves = try await cache.moveAside(bundleID: "dev.example.sample")
        XCTAssertTrue(moves.isEmpty)
        XCTAssertEqual(remaining(), ["a.mobileprovision"])
    }

    func testRejectsUnsafeBundleIDs() async {
        for bad in ["../evil", "dev/example", "-dev.example", ""] {
            do { _ = try await cache.moveAside(bundleID: bad); XCTFail("accepted \(bad)") } catch {}
        }
    }
}

final class SetupTests: XCTestCase {
    private let target = ResignTarget(name: "Demo", projectPath: "/tmp/Demo.xcodeproj",
                                      scheme: "Demo", deviceID: "00008101-000A1B2C3D4E001F")
    private let dd = URL(fileURLWithPath: "/tmp/dd")

    func testBuildArgumentsAddOverridesOnlyWhenValid() {
        var s = AppSettings()
        var args = ResignService.buildArguments(target, settings: s, derivedData: dd)
        XCTAssertFalse(args.contains { $0.hasPrefix("DEVELOPMENT_TEAM=") || $0.hasPrefix("BUNDLE_ID_PREFIX=") })
        XCTAssertEqual(args.last, "build")

        s.teamID = "ABCDE12345"
        s.bundlePrefix = "dev.example"
        args = ResignService.buildArguments(target, settings: s, derivedData: dd)
        XCTAssertTrue(args.contains("DEVELOPMENT_TEAM=ABCDE12345"))
        XCTAssertTrue(args.contains("BUNDLE_ID_PREFIX=dev.example"))
        XCTAssertEqual(args.last, "build")

        s.teamID = "bad team"
        s.bundlePrefix = "dev.example SOMETHING=1"
        args = ResignService.buildArguments(target, settings: s, derivedData: dd)
        XCTAssertFalse(args.contains { $0.hasPrefix("DEVELOPMENT_TEAM=") || $0.hasPrefix("BUNDLE_ID_PREFIX=") })
    }

    func testWorkspaceFlag() {
        var t = target
        t.projectPath = "/tmp/Demo.xcworkspace"
        XCTAssertEqual(ResignService.buildArguments(t, settings: AppSettings(), derivedData: dd)[1], "-workspace")
    }

    func testPrefixAndTeamValidation() {
        XCTAssertTrue(Validator.isValidBundlePrefix("dev.example"))
        XCTAssertTrue(Validator.isValidBundlePrefix("dev.blue-fox"))
        for bad in ["dev", "Dev.Example", "dev..x", ".dev.x", "dev.x.", "dev.ex ample", "dev.x/y", "-dev.x"] {
            XCTAssertFalse(Validator.isValidBundlePrefix(bad), bad)
        }
        XCTAssertTrue(Validator.isValidTeamID("ABCDE12345"))
        XCTAssertFalse(Validator.isValidTeamID("abcde12345"))
        XCTAssertFalse(Validator.isValidTeamID("ABCDE1234"))
    }

    func testSuggestedPrefixIsValid() {
        for _ in 0..<50 { XCTAssertTrue(Validator.isValidBundlePrefix(EnvironmentCheck.suggestPrefix())) }
    }

    func testXcodeDefaultsParsing() {
        let d: [String: Any] = [
            "DVTDeveloperAccountManagerAppleIDLists": ["IDE.Identifiers.Prod": [["identifier": "someone@example.com"]]],
            "IDEProvisioningTeamManagerLastSelectedTeamID": "ABCDE12345",
        ]
        XCTAssertTrue(EnvironmentCheck.signedIn(defaults: d))
        XCTAssertEqual(EnvironmentCheck.teamID(defaults: d), "ABCDE12345")
        XCTAssertFalse(EnvironmentCheck.signedIn(defaults: ["DVTDeveloperAccountManagerAppleIDLists": ["IDE.Identifiers.Prod": []]]))
        XCTAssertNil(EnvironmentCheck.teamID(defaults: ["IDEProvisioningTeamManagerLastSelectedTeamID": "x; rm"]))
    }

    func testDeviceDetailsParsing() {
        let json = """
        {"result":{"deviceProperties":{"name":"Test Phone","developerModeStatus":"enabled"},
                   "connectionProperties":{"pairingState":"paired","transportType":"localNetwork"}}}
        """
        let s = EnvironmentCheck.parseDetails(Data(json.utf8), udid: "00008101-000A1B2C3D4E001F")
        XCTAssertEqual(s?.paired, true)
        XCTAssertEqual(s?.developerMode, true)
        XCTAssertEqual(s?.wireless, true)
        XCTAssertNil(EnvironmentCheck.parseDetails(Data("{}".utf8), udid: "x"))

        // Paired but unreachable: developer mode is unknown, not "off".
        let locked = """
        {"result":{"deviceProperties":{"name":"Test Phone"},"connectionProperties":{"pairingState":"paired"}}}
        """
        let l = EnvironmentCheck.parseDetails(Data(locked.utf8), udid: "00008101-000A1B2C3D4E001F")
        XCTAssertEqual(l?.paired, true)
        XCTAssertNil(l?.developerMode)
        XCTAssertEqual(l?.wireless, false)
    }
}

final class UpdateConfigTests: XCTestCase {
    /// Tests run inside the app, so Bundle.main is KeepSigned.app.
    private func info(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }

    func testFeedIsHTTPSOnGitHubReleases() throws {
        let feed = try XCTUnwrap(info("SUFeedURL") as? String)
        let url = try XCTUnwrap(URL(string: feed))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "github.com")
        XCTAssertEqual(url.lastPathComponent, "appcast.xml")
    }

    /// Sparkle refuses updates without it; base64 of a 32-byte Ed25519 key.
    func testPublicKeyIsSet() throws {
        let key = try XCTUnwrap(info("SUPublicEDKey") as? String)
        XCTAssertEqual(Data(base64Encoded: key)?.count, 32, "run generate_keys and set SPARKLE_PUBLIC_KEY")
    }

    func testSignedFeedIsRequired() {
        XCTAssertEqual(info("SURequireSignedFeed") as? Bool, true)
        XCTAssertEqual(info("SUVerifyUpdateBeforeExtraction") as? Bool, true)
    }

    func testBuildNumberIsNumeric() throws {
        let build = try XCTUnwrap(info("CFBundleVersion") as? String)
        XCTAssertNotNil(Int(build))
    }
}

final class CommandRunnerTests: XCTestCase {
    func testToolIgnoringTerminateIsKilled() async throws {
        let start = Date()
        let r = try await CommandRunner.run("/bin/sh", ["-c", "trap '' TERM; while :; do sleep 0.2; done"], timeout: 0.5, killDelay: 0.5)
        XCTAssertNotEqual(r.status, 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}

final class DeveloperDirTests: XCTestCase {
    private let xcode = "/Applications/Xcode.app/Contents/Developer"
    private let clt = "/Library/Developer/CommandLineTools"

    private func override(selected: String?, env: [String: String] = [:], installed: [String]) -> String? {
        CommandRunner.developerDirOverride(environment: env, selected: selected) { installed.contains($0) }
    }

    /// With the command line tools selected, xcrun finds neither xcodebuild nor devicectl.
    func testUsesXcodeWhenOnlyCommandLineToolsAreSelected() {
        XCTAssertEqual(override(selected: clt, installed: [xcode]), xcode)
    }

    func testToolsAreStartedWithTheXcodeThatWorks() async throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: xcode + "/usr/bin/xcodebuild"))
        try XCTSkipIf(ProcessInfo.processInfo.environment["DEVELOPER_DIR"] != nil)
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/nonexistent/CommandLineTools")
        defer { try? FileManager.default.removeItem(at: link) }
        let r = try await CommandRunner.run("/bin/sh", ["-c", "echo $DEVELOPER_DIR; echo $HOME"], timeout: 10, developerLink: link.path)
        XCTAssertEqual(r.text, xcode + "\n" + NSHomeDirectory() + "\n")
    }

    func testLeavesAWorkingChoiceAlone() {
        let beta = "/Applications/Xcode-beta.app/Contents/Developer"
        XCTAssertNil(override(selected: beta, installed: [xcode, beta]))
        XCTAssertNil(override(selected: nil, installed: [xcode]), "the system already looks for Xcode.app")
        XCTAssertNil(override(selected: clt, env: ["DEVELOPER_DIR": beta], installed: [xcode, beta]))
        XCTAssertNil(override(selected: clt, installed: []), "Xcode isn't installed yet")
    }
}

@MainActor
final class OnboardingModelTests: XCTestCase {
    private let phoneA = "00008101-AAAAAAAA", phoneB = "00008101-BBBBBBBB"

    func testAnotherPhonesStatusDoesNotCount() {
        defer { try? FileManager.default.removeItem(at: ConfigStore.directory) }
        let service = ResignService()
        let model = OnboardingModel()
        model.devices = [Device(udid: phoneA, name: "a", model: "", link: .nearby),
                         Device(udid: phoneB, name: "b", model: "", link: .nearby)]
        model.deviceStatus = .init(udid: phoneA, name: "a", paired: true, developerMode: true, transport: "localNetwork")
        let steps: [OnboardingModel.Step] = [.iphone, .developerMode, .wireless]
        model.selectedDevice = phoneA
        for s in steps { XCTAssertTrue(model.done(s, service: service), s.title) }
        model.selectedDevice = phoneB
        for s in steps { XCTAssertFalse(model.done(s, service: service), s.title) }
    }

    func testAnErrorStaysOnItsOwnStep() {
        let model = OnboardingModel()
        model.message = "Team ID 應為 10 碼大寫英數"
        model.step = .prefix
        XCTAssertNil(model.message)
    }
}

final class BackoffTests: XCTestCase {
    private func dueTarget(now: Date) -> ResignTarget {
        var t = ResignTarget(name: "Demo", projectPath: "/tmp/Demo.xcodeproj", scheme: "Demo",
                             deviceID: "00008101-000A1B2C3D4E001F")
        t.expiresAt = now.addingTimeInterval(10 * 3600)
        return t
    }

    func testDelaysDoubleAndCap() {
        XCTAssertEqual(ResignTarget.backoffDelay(failures: 0), 0)
        XCTAssertEqual(ResignTarget.backoffDelay(failures: 1), 3600)
        XCTAssertEqual(ResignTarget.backoffDelay(failures: 2), 2 * 3600)
        XCTAssertEqual(ResignTarget.backoffDelay(failures: 3), 4 * 3600)
        XCTAssertEqual(ResignTarget.backoffDelay(failures: 4), 8 * 3600)
        XCTAssertEqual(ResignTarget.backoffDelay(failures: 50), 8 * 3600)
    }

    func testBackoffGatesAutoRenew() {
        let t0 = Date()
        var t = dueTarget(now: t0)
        XCTAssertTrue(t.shouldAutoRenew(now: t0))
        _ = t.recordFailure("x", startedAt: t0)
        XCTAssertFalse(t.shouldAutoRenew(now: t0.addingTimeInterval(30 * 60)))
        XCTAssertTrue(t.shouldAutoRenew(now: t0.addingTimeInterval(3600)), "next hourly tick")
        _ = t.recordFailure("x", startedAt: t0.addingTimeInterval(3600))
        XCTAssertFalse(t.shouldAutoRenew(now: t0.addingTimeInterval(2 * 3600)))
        XCTAssertTrue(t.shouldAutoRenew(now: t0.addingTimeInterval(3 * 3600)))
        t.recordSuccess()
        XCTAssertTrue(t.shouldAutoRenew(now: t0.addingTimeInterval(3 * 3600)))
        XCTAssertNil(t.failureCount)
        XCTAssertEqual(t.lastSucceeded, true)
    }

    func testSameErrorNotifiesOnce() {
        let t0 = Date()
        var t = dueTarget(now: t0)
        XCTAssertTrue(t.recordFailure("a", startedAt: t0))
        XCTAssertFalse(t.recordFailure("a", startedAt: t0))
        XCTAssertTrue(t.recordFailure("b", startedAt: t0), "different error notifies")
        XCTAssertEqual(t.failureCount, 3)
        t.recordSuccess()
        XCTAssertTrue(t.recordFailure("b", startedAt: t0), "notifies again after a success")
    }

    func testOfflineDeviceWarnsOnceInTheLastDay() {
        let now = Date()
        var t = dueTarget(now: now)
        t.expiresAt = now.addingTimeInterval(40 * 3600)
        XCTAssertFalse(t.recordOffline(now: now), "still time: shown in the menu, no notification")
        XCTAssertNotNil(t.lastMessage)
        XCTAssertTrue(t.recordOffline(now: now.addingTimeInterval(20 * 3600)))
        XCTAssertFalse(t.recordOffline(now: now.addingTimeInterval(21 * 3600)), "hourly check must not repeat it")
        XCTAssertNil(t.failureCount, "being away is not a failure, so no backoff")
    }

    func testOfflineAndFailureTakingTurnsNotifyOnceEach() {
        let now = Date()
        var t = dueTarget(now: now)
        var sent = 0
        for hour in 0..<12 {
            let at = now.addingTimeInterval(Double(hour) * 3600)
            if t.recordOffline(now: at) { sent += 1 }
            if t.recordFailure("安裝失敗", startedAt: at) { sent += 1 }
        }
        XCTAssertEqual(sent, 2)
        XCTAssertFalse(t.recordOffline(now: now))
        XCTAssertEqual(t.lastMessage, "安裝失敗", "a real failure stays visible")
        t.recordSuccess()
        XCTAssertTrue(t.recordOffline(now: now), "notifies again after a success")
    }

    func testPointingAtAnotherProjectForgetsTheOldApp() {
        let now = Date()
        var stored = dueTarget(now: now)
        stored.bundleID = "dev.example.demo"
        _ = stored.recordFailure("x", startedAt: now)
        var edited = stored
        edited.projectPath = "/tmp/Other.xcodeproj"
        edited.thresholdHours = 24
        let merged = edited.keepingRunState(of: stored)
        XCTAssertEqual(merged.id, stored.id)
        XCTAssertEqual(merged.projectPath, "/tmp/Other.xcodeproj")
        XCTAssertEqual(merged.thresholdHours, 24)
        XCTAssertNil(merged.bundleID, "must not move the old app's profile aside")
        XCTAssertNil(merged.expiresAt)
        XCTAssertNil(merged.failureCount)
    }

    func testAnotherDeviceStartsOverAndWarns() {
        let now = Date()
        var stored = dueTarget(now: now)
        stored.recordSuccess()
        stored.expiresAt = now.addingTimeInterval(6 * 86400)
        XCTAssertFalse(stored.needsAttention(now: now))
        var edited = stored
        edited.deviceID = "00008101-BBBBBBBB"
        var merged = edited.keepingRunState(of: stored)
        XCTAssertNil(merged.expiresAt, "the new phone doesn't have the app yet")
        XCTAssertTrue(merged.needsAttention(now: now), "auto-renew won't start by itself")
        merged.autoRenew = false
        XCTAssertFalse(merged.needsAttention(now: now))
    }

    @MainActor func testServiceReportsLostFilesUntilTheyAreReplaced() throws {
        let fm = FileManager.default
        for url in [ConfigStore.fileURL, ConfigStore.settingsURL] { try Data("{ not json".utf8).write(to: url) }
        defer { try? fm.removeItem(at: ConfigStore.directory) }
        let service = ResignService()
        XCTAssertTrue(service.targetsLost && service.settingsLost && service.hasWarning)

        service.updateSettings { $0.teamID = "ABCDE12345" }
        service.updateSettings { $0.onboardingDone = true }
        XCTAssertTrue(service.settingsLost, "the prefix isn't back yet")
        service.updateSettings { $0.bundlePrefix = "dev.example" }
        XCTAssertFalse(service.settingsLost)

        // A folder in the file's place makes only the target list unwritable.
        try fm.createDirectory(at: ConfigStore.fileURL.appendingPathComponent("x"), withIntermediateDirectories: true)
        service.remove(UUID())
        XCTAssertTrue(service.saveFailed && service.targetsLost)
        service.updateSettings { _ in }
        XCTAssertTrue(service.saveFailed, "saving the settings must not hide it")
        try fm.removeItem(at: ConfigStore.fileURL)
        service.remove(UUID())
        XCTAssertFalse(service.saveFailed || service.targetsLost || service.hasWarning)
    }

    /// Nothing is saved when time passes, so the icon needs its own reason to redraw.
    @MainActor func testMenuBarIconWarnsOnceTheLastDayStarts() async throws {
        defer { try? FileManager.default.removeItem(at: ConfigStore.directory) }
        var t = ResignTarget(name: "Demo", projectPath: "/nonexistent/D.xcodeproj", scheme: "Demo", deviceID: "00008101-000A1B2C3D4E001F")
        t.autoRenew = false
        t.lastSucceeded = true
        t.expiresAt = Date().addingTimeInterval(24 * 3600 + 3)
        XCTAssertTrue(ConfigStore.save([t]))
        let service = ResignService()
        XCTAssertFalse(service.hasWarning)
        try await Task.sleep(for: .seconds(3.1))
        let redrawn = expectation(description: "icon redrawn")
        withObservationTracking { _ = service.hasWarning } onChange: { redrawn.fulfill() }
        await service.renewDue()
        await fulfillment(of: [redrawn], timeout: 1)
        XCTAssertTrue(service.hasWarning)
    }

    @MainActor func testLogCanBeOpenedBeforeTheFirstRun() {
        defer { try? FileManager.default.removeItem(at: ConfigStore.directory) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: ResignService().logToOpen().path))
    }

    @MainActor func testOpeningAFullLogDoesNotRotateItAway() throws {
        defer { try? FileManager.default.removeItem(at: ConfigStore.directory) }
        try Data(count: 5_000_001).write(to: ConfigStore.logURL)
        let log = ResignService().logToOpen()
        XCTAssertEqual(try Data(contentsOf: log).count, 5_000_001)
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path + ".1"))
    }

    @MainActor func testNothingIsBuiltWhileThePrefixIsLost() async throws {
        defer { try? FileManager.default.removeItem(at: ConfigStore.directory) }
        // The project doesn't exist, so a run that isn't blocked fails validation before any tool starts.
        let t = ResignTarget(name: "Demo", projectPath: "/nonexistent/D.xcodeproj", scheme: "Demo", deviceID: "00008101-000A1B2C3D4E001F")
        XCTAssertTrue(ConfigStore.save([t]))
        try Data("{ not json".utf8).write(to: ConfigStore.settingsURL)
        let service = ResignService()
        await service.resign(t.id)
        XCTAssertNil(service.targets.first?.lastSucceeded)
        service.updateSettings { $0.bundlePrefix = "dev.example" }
        await service.resign(t.id)
        XCTAssertEqual(service.targets.first?.lastSucceeded, false, "runs again once the prefix is back")
    }

    func testSavingAnOldEditorCopyKeepsTheNewRunResults() {
        let now = Date()
        var edited = dueTarget(now: now)
        var stored = edited
        stored.expiresAt = now.addingTimeInterval(7 * 86400)
        stored.bundleID = "dev.example.demo"
        stored.recordSuccess()
        edited.name = "Renamed"
        edited.thresholdHours = 24
        let merged = edited.keepingRunState(of: stored)
        XCTAssertEqual(merged.name, "Renamed")
        XCTAssertEqual(merged.thresholdHours, 24)
        XCTAssertEqual(merged.expiresAt, stored.expiresAt)
        XCTAssertEqual(merged.bundleID, "dev.example.demo")
        XCTAssertEqual(merged.lastSucceeded, true)
    }

    func testOldConfigWithoutBackoffFieldsDecodes() throws {
        let json = #"[{"id":"\#(UUID().uuidString)","name":"Demo","projectPath":"/tmp/D.xcodeproj","scheme":"Demo","deviceID":"00008101-000A1B2C3D4E001F","thresholdHours":48,"autoRenew":true}]"#
        let t = try JSONDecoder().decode([ResignTarget].self, from: Data(json.utf8))
        XCTAssertNil(t.first?.failureCount)
    }

    func testDeviceReachability() {
        let devices = [Device(udid: "00008101-AAAAAAAA", name: "a", model: "", link: .nearby),
                       Device(udid: "00008101-BBBBBBBB", name: "b", model: "", link: .offline)]
        XCTAssertTrue(Devices.isReachable("00008101-AAAAAAAA", in: devices))
        XCTAssertFalse(Devices.isReachable("00008101-BBBBBBBB", in: devices))
        XCTAssertFalse(Devices.isReachable("00008101-CCCCCCCC", in: devices))
    }
}

final class LogRotationTests: XCTestCase {
    func testRotatesPastLimitKeepingOneOldFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("resign.log")
        Log.appendRaw(Data("aaaa".utf8), to: log, maxBytes: 5)
        Log.appendRaw(Data("bb".utf8), to: log, maxBytes: 5)   // 4 bytes before: no rotation
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "aaaabb")
        Log.appendRaw(Data("cc".utf8), to: log, maxBytes: 5)   // 6 > 5: rotate first
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "cc")
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: log.path + ".1"), encoding: .utf8), "aaaabb")
        Log.appendRaw(Data("dddd".utf8), to: log, maxBytes: 5)
        Log.appendRaw(Data("e".utf8), to: log, maxBytes: 5)
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: log.path + ".1"), encoding: .utf8), "ccdddd")
        let perms = try FileManager.default.attributesOfItem(atPath: log.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
    }
}

final class ConfigStoreTests: XCTestCase {
    func testCorruptFileIsMovedAsideNotLost() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("targets.json")
        try Data("{ not json".utf8).write(to: file)

        XCTAssertEqual(ConfigStore.load(from: file, now: Date(timeIntervalSince1970: 0)), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.count, 1)
        let moved = try XCTUnwrap(names.first)
        XCTAssertTrue(moved.hasPrefix("targets.json.corrupt-"), moved)
        XCTAssertFalse(moved.contains(":"), moved)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent(moved), encoding: .utf8), "{ not json")
    }

    func testUnreadableFileIsMovedAsideNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("targets.json")
        try Data("[]".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertEqual(ConfigStore.load(from: file), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)
        XCTAssertTrue(ConfigStore.targetsAreLost(at: file))
        XCTAssertFalse(ConfigStore.wasSetAside(dir.appendingPathComponent("settings.json")))
        XCTAssertTrue(ConfigStore.save([], to: file))
        XCTAssertFalse(ConfigStore.targetsAreLost(at: file), "no message for an old copy once a list was saved")
    }

    func testFailedSaveIsReported() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        XCTAssertFalse(ConfigStore.save([], to: dir.appendingPathComponent("targets.json")), "folder does not exist")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(ConfigStore.save([], to: dir.appendingPathComponent("targets.json")))
        XCTAssertFalse(ConfigStore.wasSetAside(dir.appendingPathComponent("targets.json")))
    }

    func testCorruptSettingsAreMovedAsideNotLost() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("settings.json")
        try Data("{ not json".utf8).write(to: file)

        _ = ConfigStore.loadSettings(from: file, now: Date(timeIntervalSince1970: 0))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.count, 1)
        let moved = try XCTUnwrap(names.first)
        XCTAssertTrue(moved.hasPrefix("settings.json.corrupt-"), moved)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent(moved), encoding: .utf8), "{ not json")
    }

    func testSettingsSavedWithATrailingNewlineStillCount() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"teamID":"ABCDE12345\n","bundlePrefix":"dev.example\n","onboardingDone":true}"#.utf8).write(to: file)
        let s = ConfigStore.loadSettings(from: file)
        XCTAssertEqual(s.bundlePrefix, "dev.example")
        XCTAssertEqual(s.teamID, "ABCDE12345")
    }

    func testUnitTestsNeverUseTheRealConfigFolder() {
        let real = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KeepSigned").path
        XCTAssertFalse(ConfigStore.settingsURL.path.hasPrefix(real))
    }

    func testMissingFileLoadsEmptyWithoutSideEffects() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(ConfigStore.load(from: dir.appendingPathComponent("targets.json")), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }
}
