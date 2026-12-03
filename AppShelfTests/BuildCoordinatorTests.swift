import Foundation
import XCTest
@testable import AppShelf

private actor MemoryLibrary: LibraryStore {
    var value: LibrarySnapshot
    init(_ value: LibrarySnapshot) { self.value = value }
    func load() async throws -> LibrarySnapshot { value }
    func save(_ snapshot: LibrarySnapshot) async throws { value = snapshot }
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        var updated = value
        try mutation(&updated)
        value = updated
        return updated
    }
}

private actor FakeDevices: DeviceService {
    var apps: [DeviceApp] = []
    var installs = 0
    var launches = 0
    var uninstallCalls = 0
    let failInstall: Bool
    let mismatchIdentity: Bool
    init(failInstall: Bool = false, mismatchIdentity: Bool = false) { self.failInstall = failInstall; self.mismatchIdentity = mismatchIdentity }
    func discoverPairedDevices() async throws -> [DeviceSelection] { [testDevice] }
    func listApps(deviceID: String) async throws -> [DeviceApp] { apps }
    func install(appURL: URL, deviceID: String) async throws {
        installs += 1
        if failInstall { throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "install failed"]) }
        apps = [DeviceApp(bundleID: mismatchIdentity ? "other.app" : "example.app", version: "1")]
    }
    func launch(bundleID: String, deviceID: String) async throws { launches += 1 }
    func counts() -> (Int, Int, Int) { (installs, launches, uninstallCalls) }
}

private final class FakeBuilder: AppBuilding, @unchecked Sendable {
    let fail: Bool
    let hold: Bool
    private let lock = NSLock()
    private var builds = 0
    init(fail: Bool, hold: Bool) { self.fail = fail; self.hold = hold }
    var buildCount: Int { lock.withLock { builds } }
    func build(_ request: BuildRequest) async throws -> BuildOutput {
        lock.withLock { builds += 1 }
        if hold { try await Task.sleep(for: .seconds(30)) }
        if fail { throw OperationError.buildFailed("fixture build failure") }
        return BuildOutput(appURL: URL(fileURLWithPath: "/tmp/App with space.app"), stdout: "", stderr: "")
    }
}

private struct FakeArtifactInspector: ArtifactInspector {
    func inspect(appURL: URL) async throws -> SignedArtifact {
        SignedArtifact(appURL: appURL, bundleID: "example.app", sha256: "abc123", embeddedProfileExpiry: Date(timeIntervalSince1970: 2_000_000_000))
    }
}

final class BuildCoordinatorTests: XCTestCase {
    func testBuildFailureDoesNotInstall() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected failure") }
        catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0); XCTAssertEqual(counts.2, 0)
    }

    func testCancellationDuringBuildDoesNotInstallOrLaunch() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: false, hold: true))
        let task = Task { try await coordinator.run(request, device: testDevice, progress: { _, _ in }) }
        try await Task.sleep(for: .milliseconds(100))
        await coordinator.cancel(operationID: request.operationID)
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
    }

    func testSuccessfulInstallSavesProvenanceAndUnchangedExpiryMessage() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 2_000_000_000)
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: oldExpiry)
        let outcome = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "abc123")
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.deviceID, testDevice.id)
        XCTAssertTrue(outcome.result.message.contains("unchanged"))
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 1); XCTAssertEqual(counts.2, 0)
    }

    func testInstallFailureDoesNotLaunch() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: false, hold: false), failInstall: true)
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected failure") } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 0); XCTAssertEqual(counts.2, 0)
    }

    func testIdentityMismatchDoesNotSaveProvenanceOrLaunch() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), mismatchIdentity: true)
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected identity mismatch") } catch { }
        let snapshot = try await library.load()
        XCTAssertNil(snapshot.projects.first?.lastInstallation)
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 0)
    }

    func testCancellationFromInstallProgressDoesNotInstall() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        do {
            _ = try await coordinator.run(request, device: testDevice) { stage, _ in
                if stage == .installing { await coordinator.cancel(operationID: request.operationID) }
            }
            XCTFail("Expected cancellation")
        } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
    }

    func testCancellationFromLaunchProgressDoesNotLaunch() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        do {
            _ = try await coordinator.run(request, device: testDevice) { stage, _ in
                if stage == .launching { await coordinator.cancel(operationID: request.operationID) }
            }
            XCTFail("Expected cancellation")
        } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 0)
    }

    func testOpenCancellationFromLaunchProgressDoesNotLaunch() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false))
        _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
        let snapshot = try await library.load()
        let project = try XCTUnwrap(snapshot.projects.first)
        do {
            try await coordinator.open(project: project, device: testDevice) { stage, _ in
                if stage == .launching { withUnsafeCurrentTask { $0?.cancel() } }
            }
            XCTFail("Expected cancellation")
        } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 1)
    }

    func testCallerProjectURLOrSettingsCannotOverrideTrustedRecord() async throws {
        let builder = FakeBuilder(fail: false, hold: false)
        let (coordinator, devices, request, _) = try setup(builder: builder)
        var requests = [request, request, request]
        requests[0].projectURL = FileManager.default.temporaryDirectory.appendingPathComponent("different project.xcodeproj")
        requests[1].project.buildSettings.scheme = "AttackerScheme"
        requests[2].derivedDataURL = FileManager.default.temporaryDirectory.appendingPathComponent("foreign-derived-data")
        for altered in requests {
            do { _ = try await coordinator.run(altered, device: testDevice, progress: { _, _ in }); XCTFail("Expected rejection") } catch { }
        }
        XCTAssertEqual(builder.buildCount, 0)
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 0)
    }

    private func setup(builder: FakeBuilder, previousExpiry: Date? = nil, failInstall: Bool = false, mismatchIdentity: Bool = false) throws
        -> (BuildCoordinator, FakeDevices, BuildRequest, MemoryLibrary) {
        let projectURL = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString).xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let bookmarkData = try projectURL.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
            bookmark: ProjectBookmark(data: bookmarkData, displayPath: projectURL.path, isStale: false),
            buildSettings: ProjectBuildSettings(scheme: "Fixture", configuration: "Debug"), trustedForBuildScripts: true,
            lastInstallation: previousExpiry.map { InstallationProvenance(deviceID: testDevice.id, bundleID: "example.app", artifactSHA256: "old", embeddedProfileExpiry: $0, installedAt: $0, lastObservedAt: $0) })
        let library = MemoryLibrary(LibrarySnapshot(projects: [project]))
        let devices = FakeDevices(failInstall: failInstall, mismatchIdentity: mismatchIdentity)
        let coordinator = BuildCoordinator(library: library, deviceService: devices, builder: builder,
            artifactInspector: FakeArtifactInspector(), logStore: FailureLogStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        let request = BuildRequest(project: project, projectURL: projectURL,
            derivedDataURL: BuildCoordinator.derivedDataDirectory(for: project), destinationDeviceID: testDevice.id)
        return (coordinator, devices, request, library)
    }
}

private let testDevice = DeviceSelection(id: "device-id", name: "Fixture iPhone", platform: "iOS", pairingState: "paired",
    lastObservation: DeviceObservation(observedAt: Date(), connectionState: .connected, transport: "USB"))
