import Foundation
import XCTest
@testable import AppShelf

private actor ProfileCommandRunner: CommandRunning {
    var profiles: [String: Data]
    init(profiles: [String: Data]) { self.profiles = profiles }
    func run(_ request: CommandRequest) async throws -> CommandOutput {
        let requestedPath = request.arguments.last ?? ""
        let data = profiles.first { requestedPath.hasSuffix($0.key) || $0.key.hasSuffix(requestedPath) }?.value
        guard let data,
              let text = String(data: data, encoding: .utf8) else {
            return CommandOutput(stdout: "", stderr: "missing profile", terminationStatus: 1)
        }
        return CommandOutput(stdout: text, stderr: "", terminationStatus: 0)
    }
}

final class ArtifactInspectorTests: XCTestCase {
    func testEarliestAppOrExtensionExpiryAndDigestStability() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        let appex = root.appendingPathComponent("PlugIns/Share.appex")
        try makeBundle(appex, id: "com.example.demo.share", expiry: date.addingTimeInterval(-100))
        let profiles = [root.standardizedFileURL.appendingPathComponent("embedded.mobileprovision").path: profile(date, "TEAM", "TEAM.com.example.demo"),
                        appex.standardizedFileURL.appendingPathComponent("embedded.mobileprovision").path: profile(date.addingTimeInterval(-100), "TEAM", "TEAM.com.example.demo.share")]
        let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(profiles: profiles)))
        let decoded = try await ProfileDecoder(commandRunner: ProfileCommandRunner(profiles: profiles)).decode(profileURL: root.appendingPathComponent("embedded.mobileprovision"))
        XCTAssertEqual(decoded.teamIdentifier, "TEAM")
        let first = try await inspector.inspect(appURL: root)
        XCTAssertEqual(first.embeddedProfileExpiry, date.addingTimeInterval(-100))
        let stable = try await inspector.inspect(appURL: root)
        XCTAssertEqual(stable.sha256, first.sha256)
        try Data("changed".utf8).write(to: root.appendingPathComponent("payload"))
        let changed = try await inspector.inspect(appURL: root)
        XCTAssertNotEqual(changed.sha256, first.sha256)
    }

    func testAbsentMalformedOrMismatchedExtensionProfileFailsInspection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        let appex = root.appendingPathComponent("PlugIns/Share.appex")
        try makeBundle(appex, id: "com.example.demo.share", expiry: date)
        let appProfile = root.standardizedFileURL.appendingPathComponent("embedded.mobileprovision").path
        let extProfile = appex.standardizedFileURL.appendingPathComponent("embedded.mobileprovision").path
        let validApp = profile(date, "TEAM", "TEAM.com.example.demo")
        let cases: [[String: Data]] = [
            [appProfile: validApp],
            [appProfile: validApp, extProfile: Data("not a plist".utf8)],
            [appProfile: validApp, extProfile: profile(date, "OTHER", "OTHER.com.example.demo.share")]
        ]
        for profiles in cases {
            let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(profiles: profiles)))
            do { _ = try await inspector.inspect(appURL: root); XCTFail("invalid extension profile must be unknown") }
            catch { }
        }
    }

    func testNestedExtensionExpiryIsIncludedAndInvalidProfileFailsInspection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        let nestedExtension = root.appendingPathComponent("Frameworks/Wrapper/PlugIns/Nested.appex")
        try makeBundle(nestedExtension, id: "com.example.demo.nested", expiry: date.addingTimeInterval(-300))
        let appProfile = root.appendingPathComponent("embedded.mobileprovision").path
        let extensionProfile = nestedExtension.appendingPathComponent("embedded.mobileprovision").path
        let profiles = [appProfile: profile(date, "TEAM", "TEAM.com.example.demo"),
                        extensionProfile: profile(date.addingTimeInterval(-300), "TEAM", "TEAM.com.example.demo.nested")]
        let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(profiles: profiles)))
        let result = try await inspector.inspect(appURL: root)
        XCTAssertEqual(result.embeddedProfileExpiry, date.addingTimeInterval(-300))

        let invalidProfiles = [appProfile: profiles[appProfile]!,
                               extensionProfile: profile(date, "OTHER", "OTHER.com.example.demo.nested")]
        let invalidInspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(profiles: invalidProfiles)))
        do { _ = try await invalidInspector.inspect(appURL: root); XCTFail("invalid nested extension profile must fail inspection") }
        catch { }
    }

    func testEscapingSymlinkFailsInspectionInsteadOfOmittingExternalContent() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = parent.appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: parent) }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        let external = parent.appendingPathComponent("outside-payload")
        try Data("outside v1".utf8).write(to: external)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let link = root.appendingPathComponent("Resources/external-payload")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: external)
        let profilePath = root.appendingPathComponent("embedded.mobileprovision").path
        let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(
            profiles: [profilePath: profile(date, "TEAM", "TEAM.com.example.demo")])))
        do { _ = try await inspector.inspect(appURL: root); XCTFail("escaping symlink must fail inspection") }
        catch { }
        try Data("outside v2".utf8).write(to: external)
        do { _ = try await inspector.inspect(appURL: root); XCTFail("changed external target must still fail inspection") }
        catch { }
    }

    func testAppearsAsExtensionSymlinkIsRejectedEvenWhenTargetIsInsideBundle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        let realExtension = root.appendingPathComponent("ExtensionPayload", isDirectory: true)
        try makeBundle(realExtension, id: "com.example.demo.share", expiry: date.addingTimeInterval(-50))
        let alias = root.appendingPathComponent("PlugIns/Share.appex")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: realExtension)
        let profilePath = root.appendingPathComponent("embedded.mobileprovision").path
        let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(
            profiles: [profilePath: profile(date, "TEAM", "TEAM.com.example.demo")])))
        do { _ = try await inspector.inspect(appURL: root); XCTFail("symlinked extension entry must fail inspection") }
        catch { }
    }

    func testDanglingInBundleSymlinkFailsInspection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Demo.app")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        let danglingLink = root.appendingPathComponent("Resources/missing")
        try FileManager.default.createDirectory(at: danglingLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: danglingLink.path, withDestinationPath: "../does-not-exist")
        let profilePath = root.appendingPathComponent("embedded.mobileprovision").path
        let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: ProfileCommandRunner(
            profiles: [profilePath: profile(date, "TEAM", "TEAM.com.example.demo")])))
        do { _ = try await inspector.inspect(appURL: root); XCTFail("dangling symlink must fail inspection") }
        catch { }
    }

    func testUnreadableSubtreeFailsInsteadOfReturningPartialDigest() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Demo.app")
        let blocked = root.appendingPathComponent("Resources/Blocked", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: blocked.path)
            try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        try makeBundle(root, id: "com.example.demo", expiry: date)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked.path)
        let profilePath = root.appendingPathComponent("embedded.mobileprovision").path
        let runner = ProfileCommandRunner(profiles: [profilePath: profile(date, "TEAM", "TEAM.com.example.demo")])
        let inspector = SignedArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: runner))
        do { _ = try await inspector.inspect(appURL: root); XCTFail("unreadable subtree must fail inspection") }
        catch { }
    }

    private func makeBundle(_ url: URL, id: String, expiry: Date) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if url.pathExtension == "app" {
            try FileManager.default.createDirectory(at: url.appendingPathComponent("PlugIns"), withIntermediateDirectories: true)
        }
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
        try data.write(to: url.appendingPathComponent("Info.plist"))
        let profileData = profile(expiry, "TEAM", "TEAM.\(id)")
        try profileData.write(to: url.appendingPathComponent("embedded.mobileprovision"))
    }

    private func profile(_ expiry: Date, _ team: String, _ appID: String) -> Data {
        let plist: [String: Any] = ["ExpirationDate": expiry, "TeamIdentifier": [team],
                                    "Entitlements": ["application-identifier": appID]]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
    }
}
