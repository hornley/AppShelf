import Foundation
import XCTest
@testable import AppShelf

private actor MemoryLibrary: LibraryStore {
    var value: LibrarySnapshot
    var failOperationResultSave = false
    var inventoryUpdateGate: AsyncGate?
    var inventorySaveCount = 0
    init(_ value: LibrarySnapshot) { self.value = value }
    func load() async throws -> LibrarySnapshot { value }
    func save(_ snapshot: LibrarySnapshot) async throws { value = snapshot }
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        var updated = value
        try mutation(&updated)
        if updated.installedAppsByDeviceID != value.installedAppsByDeviceID,
           let inventoryUpdateGate {
            self.inventoryUpdateGate = nil
            await inventoryUpdateGate.suspend()
        }
        if failOperationResultSave, updated.lastOperation?.stage == .failed { throw NSError(domain: "fixture", code: 20) }
        value = updated
        return updated
    }
    func recordInstalledApps(deviceID: String, apps: [DeviceApp], observedAt: Date = .now) async throws -> LibrarySnapshot {
        inventorySaveCount += 1
        return try await update { snapshot in
            snapshot.installedAppsByDeviceID[deviceID] = InstalledAppsSnapshot(observedAt: observedAt,
                apps: apps.map { InstalledApp(bundleID: $0.bundleID, displayName: $0.displayName,
                                               version: $0.version, metadata: $0.metadata) })
        }
    }
    func failResultSave() { failOperationResultSave = true }
    func suspendNextInventorySave(on gate: AsyncGate) { inventoryUpdateGate = gate }
}

private actor AsyncGate {
    private var enteredContinuation: CheckedContinuation<Bool, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var isEntered = false
    private var isReleased = false
    func suspend() async {
        isEntered = true
        enteredContinuation?.resume(returning: true)
        enteredContinuation = nil
        await withCheckedContinuation { continuation in
            if isReleased { continuation.resume() } else { releaseContinuation = continuation }
        }
    }
    func waitUntilEntered(timeout: Duration = .seconds(5)) async -> Bool {
        if isEntered { return true }
        return await withCheckedContinuation { continuation in
            enteredContinuation = continuation
            Task.detached {
                try? await Task.sleep(for: timeout)
                await self.expireEntryWait()
            }
        }
    }
    private func expireEntryWait() {
        guard !isEntered else { return }
        enteredContinuation?.resume(returning: false)
        enteredContinuation = nil
    }
    func release() {
        isReleased = true
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private actor BuilderCommandFixture: CommandRunning {
    private var outputs: [CommandOutput]
    private let startupFailureAt: Int?
    private let startupFailureDiagnostic: String
    private var calls = 0

    init(outputs: [CommandOutput], startupFailureAt: Int? = nil,
         startupFailureDiagnostic: String = "Unable to start xcodebuild") {
        self.outputs = outputs
        self.startupFailureAt = startupFailureAt
        self.startupFailureDiagnostic = startupFailureDiagnostic
    }

    func run(_ request: CommandRequest) async throws -> CommandOutput {
        calls += 1
        if calls == startupFailureAt {
            throw NSError(domain: "FixtureProcess", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: startupFailureDiagnostic])
        }
        return outputs.removeFirst()
    }
}

private actor FakeDevices: DeviceService {
    var apps: [DeviceApp] = []
    var installs = 0
    var launches = 0
    var uninstallCalls = 0
    let failInstall: Bool
    let mismatchIdentity: Bool
    var querySequence: [[DeviceApp]] = []
    var queryIndex = 0
    var queryFailures = Set<Int>()
    var removalFailure = false
    var events: [String] = []
    var deviceIDs = [testDevice.id]
    var discoverySequence: [[DeviceSelection]] = []
    var discoveryIndex = 0
    var discoveryFailureDetail: String?
    var installCommandFailure: DeviceServiceCommandFailure?
    var launchCommandFailure: DeviceServiceCommandFailure?
    var queryCommandFailure: DeviceServiceCommandFailure?
    var installFailureDetail = "install failed"
    var discoveryGate: AsyncGate?
    var launchGate: AsyncGate?
    var queryGates: [Int: AsyncGate] = [:]
    var firstQueryAssertion: (@Sendable () async -> Bool)?
    var firstQueryAssertionPassed: Bool?
    init(failInstall: Bool = false, mismatchIdentity: Bool = false) { self.failInstall = failInstall; self.mismatchIdentity = mismatchIdentity }
    func configure(queries: [[DeviceApp]], failing: Set<Int> = [], removeFails: Bool = false,
                   deviceIDs: [String] = [testDevice.id]) {
        querySequence = queries; queryFailures = failing; removalFailure = removeFails; self.deviceIDs = deviceIDs
    }
    func configureDiscoveries(_ values: [[DeviceSelection]]) { discoverySequence = values; discoveryIndex = 0 }
    func configureDiscoveryFailure(_ detail: String?) { discoveryFailureDetail = detail }
    func configureInstallCommandFailure(_ failure: DeviceServiceCommandFailure?) { installCommandFailure = failure }
    func configureLaunchCommandFailure(_ failure: DeviceServiceCommandFailure?) { launchCommandFailure = failure }
    func configureQueryCommandFailure(_ failure: DeviceServiceCommandFailure?) { queryCommandFailure = failure }
    func configureInstallFailureDetail(_ detail: String) { installFailureDetail = detail }
    func suspendDiscovery(on gate: AsyncGate) { discoveryGate = gate }
    func suspendLaunch(on gate: AsyncGate) { launchGate = gate }
    func suspendQuery(_ index: Int, on gate: AsyncGate) { queryGates[index] = gate }
    func assertOnFirstQuery(_ assertion: @escaping @Sendable () async -> Bool) { firstQueryAssertion = assertion }
    func firstQueryPassedAssertion() -> Bool? { firstQueryAssertionPassed }
    func discoverPairedDevices() async throws -> [DeviceSelection] {
        events.append("discover")
        if let discoveryFailureDetail {
            throw NSError(domain: "fixture", code: 4, userInfo: [NSLocalizedDescriptionKey: discoveryFailureDetail])
        }
        discoveryIndex += 1
        if let discoveryGate { await discoveryGate.suspend(); self.discoveryGate = nil }
        if discoveryIndex <= discoverySequence.count { return discoverySequence[discoveryIndex - 1] }
        return deviceIDs.map { DeviceSelection(id: $0, name: "Fixture iPhone", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: Date(), connectionState: .connected, transport: "USB", isLocked: false)) }
    }
    func listApps(deviceID: String) async throws -> [DeviceApp] {
        queryIndex += 1; events.append("query:\(deviceID):\(queryIndex)")
        if queryIndex == 1, let firstQueryAssertion { firstQueryAssertionPassed = await firstQueryAssertion() }
        if let gate = queryGates.removeValue(forKey: queryIndex) { await gate.suspend() }
        if queryFailures.contains(queryIndex) { throw NSError(domain: "fixture", code: 2) }
        if let queryCommandFailure { throw queryCommandFailure }
        if queryIndex <= querySequence.count { return querySequence[queryIndex - 1] }
        return apps
    }
    func install(appURL: URL, deviceID: String) async throws {
        events.append("install:\(deviceID)")
        installs += 1
        if failInstall {
            if let installCommandFailure { throw installCommandFailure }
            throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: installFailureDetail])
        }
        apps = [DeviceApp(bundleID: mismatchIdentity ? "other.app" : "example.app", version: "1")]
    }
    func launch(bundleID: String, deviceID: String) async throws {
        launches += 1; events.append("launch")
        if let launchCommandFailure { throw launchCommandFailure }
        if let launchGate { await launchGate.suspend() }
    }
    func removeApp(bundleID: String, deviceID: String) async throws {
        events.append("remove:\(deviceID):\(bundleID)")
        if removalFailure { throw NSError(domain: "fixture", code: 3) }
    }
    func counts() -> (Int, Int, Int) { (installs, launches, uninstallCalls) }
    func recordedEvents() -> [String] { events }
}

private final class FakeBuilder: AppBuilding, @unchecked Sendable {
    let fail: Bool
    let hold: Bool
    let failureDetail: String
    let processBackedFailure: Bool
    let startupFailure: Bool
    let productURL: URL
    private let lock = NSLock()
    private var builds = 0
    init(fail: Bool, hold: Bool, failureDetail: String = "fixture build failure", processBackedFailure: Bool = false,
         startupFailure: Bool = false, productURL: URL = URL(fileURLWithPath: "/tmp/App with space.app")) {
        self.fail = fail; self.hold = hold; self.failureDetail = failureDetail
        self.processBackedFailure = processBackedFailure; self.startupFailure = startupFailure; self.productURL = productURL
    }
    var buildCount: Int { lock.withLock { builds } }
    func build(_ request: BuildRequest) async throws -> BuildOutput {
        lock.withLock { builds += 1 }
        if hold { try await Task.sleep(for: .seconds(30)) }
        if startupFailure {
            throw NSError(domain: "FixtureProcessBuilder", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: failureDetail])
        }
        if fail {
            if processBackedFailure {
                let output = CommandOutput(stdout: "", stderr: failureDetail, terminationStatus: 65)
                throw OperationError.processFailure(category: .build, logCategory: .build, diagnostic: failureDetail,
                                                     output: output, summary: .xcodebuild)
            }
            throw OperationError.buildFailed(failureDetail)
        }
        return BuildOutput(appURL: productURL, stdout: "", stderr: "")
    }
}

private struct FakeArtifactInspector: ArtifactInspector {
    func inspect(appURL: URL) async throws -> SignedArtifact {
        SignedArtifact(appURL: appURL, bundleID: "example.app", sha256: "abc123", embeddedProfileExpiry: Date(timeIntervalSince1970: 2_000_000_000))
    }
}

private struct FailingArtifactInspector: ArtifactInspector {
    var diagnostic: String
    func inspect(appURL: URL) async throws -> SignedArtifact { throw NSError(domain: "FixtureArtifact", code: 1,
        userInfo: [NSLocalizedDescriptionKey: diagnostic]) }
}

final class BuildCoordinatorTests: XCTestCase {
    func testRealBuilderBuildFailureRedactsReportedProductDirectoryAndRetainsProcessContext() async throws {
        let productDirectory = "/tmp/fixture-private-products-\(UUID().uuidString)"
        let appFile = "\(productDirectory)/Fixture.app/Contents/Private.txt"
        let prefix = String(repeating: "x", count: 1_970) + " error writing "
        let diagnostic = prefix + appFile
        let settings = #"[{"buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","FULL_PRODUCT_NAME":"Fixture.app","TARGET_BUILD_DIR":"\#(productDirectory)"}}]"#
        let runner = BuilderCommandFixture(outputs: [
            CommandOutput(stdout: settings, stderr: "", terminationStatus: 0),
            CommandOutput(stdout: "", stderr: diagnostic, terminationStatus: 65)
        ])
        let (coordinator, _, request, library) = try setup(builder: XcodeAppBuilder(commandRunner: runner))

        do {
            _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
            XCTFail("Expected build failure")
        } catch { }

        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(log.contains("[redacted path]"))
        XCTAssertFalse(log.contains(productDirectory))
        XCTAssertFalse(log.contains("fixture-private-products-"))
        XCTAssertFalse(log.contains("Fixture.app/Contents/Private.txt"))
        XCTAssertTrue(log.contains("Command: xcodebuild"))
        XCTAssertTrue(log.contains("Exit status: 65"))
    }

    func testRealBuilderStartupFailureAfterSettingsRedactsProductDirectoryWithoutFabricatedProcessContext() async throws {
        let productDirectory = "/tmp/fixture-startup-products-\(UUID().uuidString)"
        let diagnostic = "Unable to start xcodebuild while preparing \(productDirectory)/Fixture.app"
        let settings = #"[{"buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","FULL_PRODUCT_NAME":"Fixture.app","TARGET_BUILD_DIR":"\#(productDirectory)"}}]"#
        let runner = BuilderCommandFixture(outputs: [CommandOutput(stdout: settings, stderr: "", terminationStatus: 0)],
                                           startupFailureAt: 2,
                                           startupFailureDiagnostic: diagnostic)
        let (coordinator, _, request, library) = try setup(builder: XcodeAppBuilder(commandRunner: runner))

        do {
            _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
            XCTFail("Expected builder startup failure")
        } catch { }

        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(log.contains("Unable to start xcodebuild while preparing [redacted path]/Fixture.app"))
        XCTAssertFalse(log.contains(productDirectory))
        XCTAssertFalse(log.contains("fixture-startup-products-"))
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
        XCTAssertFalse(log.contains("stderr (tail):"))
        XCTAssertFalse(log.contains("stdout (tail):"))
    }

    func testArtifactFailureRedactsCustomProductDirectoryOutsideHomeAndDerivedData() async throws {
        let productDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-products-\(UUID().uuidString)", isDirectory: true)
        let productURL = productDirectory.appendingPathComponent("Fixture.app")
        let diagnostic = "Could not inspect \(productDirectory.path)/Symbols/Private.dSYM"
        let builder = FakeBuilder(fail: false, hold: false, productURL: productURL)
        let (coordinator, _, request, library) = try setup(builder: builder,
            artifactInspector: FailingArtifactInspector(diagnostic: diagnostic))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected failure") }
        catch { }
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertFalse(log.contains(productDirectory.path))
        XCTAssertTrue(log.contains("Could not inspect [redacted path]/Symbols/Private.dSYM"))
    }

    func testBuildProcessFailureRedactsExternalSourcePathAcrossDiagnosticBoundary() async throws {
        let sourceDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-source-\(UUID().uuidString)", isDirectory: true)
        let sourcePath = sourceDirectory.appendingPathComponent("Sources/Private.swift").path
        let fillerCount = 1_970
        let diagnosticPrefix = String(repeating: "x", count: fillerCount) + " compiling "
        let diagnostic = diagnosticPrefix + sourcePath
        let truncatedSourcePathPrefix = String(sourcePath.prefix(2_000 - diagnosticPrefix.count))
        let (coordinator, _, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: diagnostic, processBackedFailure: true))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected build failure") }
        catch { }
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertFalse(log.contains(sourcePath))
        XCTAssertFalse(log.contains(truncatedSourcePathPrefix))
        XCTAssertFalse(log.contains(sourceDirectory.path))
        XCTAssertFalse(log.contains("external-source-"))
        XCTAssertTrue(log.contains("Command: xcodebuild"))
        XCTAssertTrue(log.contains("Exit status: 65"))
    }

    func testInstallFailureRedactsCustomProductDirectoryOutsideHomeAndDerivedData() async throws {
        let productDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-install-products-\(UUID().uuidString)", isDirectory: true)
        let productURL = productDirectory.appendingPathComponent("Fixture.app")
        let diagnostic = "Install failed while reading \(productDirectory.path)/Symbols/Private.dSYM"
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false,
            productURL: productURL), failInstall: true)
        await devices.configureInstallFailureDetail(diagnostic)
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected install failure") }
        catch { }
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertFalse(log.contains(productDirectory.path))
        XCTAssertTrue(log.contains("Install failed while reading [redacted path]/Symbols/Private.dSYM"))
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
    }

    func testBuilderStartupFailureLogsUnavailableCommandWithoutFabricatedOutput() async throws {
        let (coordinator, _, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false,
            failureDetail: "Unable to start xcodebuild; see \(FileManager.default.temporaryDirectory.path)/Sources/App.swift",
            startupFailure: true))
        do {
            _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
            XCTFail("Expected builder startup failure")
        } catch { }

        let snapshot = try await library.load()
        let path = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(log.contains("Error category: build"))
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
        XCTAssertFalse(log.contains("stderr (tail):"))
        XCTAssertFalse(log.contains("stdout (tail):"))
        XCTAssertFalse(log.contains(request.projectURL.path))
        XCTAssertFalse(log.contains(request.projectURL.deletingLastPathComponent().appendingPathComponent("Sources/App.swift").path))
    }

    func testBuildFailureDoesNotInstall() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected failure") }
        catch { }
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.projectID, request.project.id)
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

    func testCancellingRunWhileInventoryFailsReturnsCancellation() async throws {
        let logDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: logDirectory) }
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false),
                                                                  logDirectory: logDirectory)
        let gate = AsyncGate()
        await devices.configure(queries: [[]], failing: [1])
        await devices.suspendQuery(1, on: gate)
        let task = Task { try await coordinator.run(request, device: testDevice, progress: { _, _ in }) }
        let queryEntered = await gate.waitUntilEntered()
        XCTAssertTrue(queryEntered)
        await coordinator.cancel(operationID: request.operationID)
        await gate.release()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Expected cancellation, got \(error)") }

        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.stage, .cancelled)
        XCTAssertNil(snapshot.lastOperation?.failureLogPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logDirectory.path))
        let recovery = await coordinator.recovery(for: request.operationID)
        XCTAssertNil(recovery)
        let events = await devices.recordedEvents()
        XCTAssertEqual(events.filter { $0.hasPrefix("query:") }.count, 1)
        XCTAssertFalse(events.contains("launch"))
    }

    func testIdleTunnelAllowsRunAndOpen() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false))
        let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "USB", isLocked: false))
        await devices.configureDiscoveries([[idle], [idle], [idle]])
        _ = try await coordinator.run(request, device: idle, progress: { _, _ in })
        let loaded = try await library.load()
        let project = try XCTUnwrap(loaded.projects.first)
        try await coordinator.open(project: project, operationID: UUID(), device: idle, progress: { _, _ in })
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1)
        XCTAssertEqual(counts.1, 2)
    }

    func testIdleUnreachableDeviceStopsBeforeBuilding() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 1_000_000_000)
        let builder = FakeBuilder(fail: false, hold: false)
        let (coordinator, devices, request, library) = try setup(builder: builder, previousExpiry: oldExpiry)
        let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "Wi-Fi", isLocked: false))
        await devices.configureDiscoveries([[idle]])
        await devices.configure(queries: [[]], failing: [1])
        do { _ = try await coordinator.run(request, device: idle, progress: { _, _ in }); XCTFail("Expected unavailable device") }
        catch let error as OperationError { XCTAssertEqual(error.category, .deviceUnavailable) }
        catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(builder.buildCount, 0)
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.stage, .failed)
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "old")
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.embeddedProfileExpiry, oldExpiry)
    }

    func testIdleReachableDeviceIsContactedBeforeBuilding() async throws {
        let builder = FakeBuilder(fail: false, hold: false)
        let (coordinator, devices, request, _) = try setup(builder: builder)
        let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "Wi-Fi", isLocked: false))
        await devices.configureDiscoveries([[idle]])
        _ = try await coordinator.run(request, device: idle, progress: { _, _ in })
        let events = await devices.recordedEvents()
        XCTAssertEqual(events, ["discover", "query:\(testDevice.id):1", "discover", "install:\(testDevice.id)", "query:\(testDevice.id):2", "launch"])
        XCTAssertEqual(builder.buildCount, 1)
    }

    func testConnectedDeviceIsNotContactedBeforeBuilding() async throws {
        let builder = FakeBuilder(fail: false, hold: false)
        let (coordinator, devices, request, _) = try setup(builder: builder)
        _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
        let events = await devices.recordedEvents()
        XCTAssertEqual(events, ["discover", "discover", "install:\(testDevice.id)", "query:\(testDevice.id):1", "launch"])
        XCTAssertEqual(builder.buildCount, 1)
    }

    func testCancellationWhileContactingIdleDeviceDoesNotBuild() async throws {
        let commandFailure = DeviceServiceCommandFailure(diagnostic: "CoreDevice could not connect", output: CommandOutput(stdout: "", stderr: "CoreDevice could not connect", terminationStatus: 74), summary: .devicectlDeviceInfoApps, category: .inventory)
        for mode in 0..<3 {
            let builder = FakeBuilder(fail: false, hold: false)
            let (coordinator, devices, request, library) = try setup(builder: builder)
            let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
                lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "Wi-Fi", isLocked: false))
            let gate = AsyncGate()
            await devices.configureDiscoveries([[idle]])
            await devices.configure(queries: [[]], failing: mode == 1 ? [1] : [])
            if mode == 2 { await devices.configureQueryCommandFailure(commandFailure) }
            await devices.suspendQuery(1, on: gate)
            let task = Task { try await coordinator.run(request, device: idle, progress: { _, _ in }) }
            let entered = await gate.waitUntilEntered()
            XCTAssertTrue(entered)
            await coordinator.cancel(operationID: request.operationID)
            await gate.release()
            do { _ = try await task.value; XCTFail("Expected cancellation") }
            catch is CancellationError { }
            catch { XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(builder.buildCount, 0)
            let counts = await devices.counts()
            XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
            let snapshot = try await library.load()
            XCTAssertEqual(snapshot.lastOperation?.stage, .cancelled)
            XCTAssertEqual(snapshot.lastOperation?.message, "Operation cancelled; no later stage was started.")
            XCTAssertNil(snapshot.lastOperation?.failureLogPath)
        }
    }

    func testCancellationDuringDiscoveryDoesNotContactIdleDevice() async throws {
        let builder = FakeBuilder(fail: false, hold: false)
        let (coordinator, devices, request, library) = try setup(builder: builder)
        let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "Wi-Fi", isLocked: false))
        let gate = AsyncGate()
        await devices.configureDiscoveries([[idle]])
        await devices.suspendDiscovery(on: gate)
        let task = Task { try await coordinator.run(request, device: idle, progress: { _, _ in }) }
        let entered = await gate.waitUntilEntered()
        XCTAssertTrue(entered)
        await coordinator.cancel(operationID: request.operationID)
        await gate.release()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Unexpected error: \(error)") }
        let events = await devices.recordedEvents()
        XCTAssertFalse(events.contains { $0.hasPrefix("query:") })
        XCTAssertEqual(builder.buildCount, 0)
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.stage, .cancelled)
        XCTAssertEqual(snapshot.lastOperation?.message, "Operation cancelled; no later stage was started.")
    }

    func testIdleContactCommandFailureLogsTheFailedCommand() async throws {
        let builder = FakeBuilder(fail: false, hold: false)
        let logDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: logDirectory) }
        let (coordinator, devices, request, library) = try setup(builder: builder, logDirectory: logDirectory)
        let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "Wi-Fi", isLocked: false))
        let failure = DeviceServiceCommandFailure(diagnostic: "CoreDevice could not connect", output: CommandOutput(stdout: "", stderr: "CoreDevice could not connect", terminationStatus: 74), summary: .devicectlDeviceInfoApps, category: .inventory)
        await devices.configureDiscoveries([[idle]])
        await devices.configureQueryCommandFailure(failure)
        do { _ = try await coordinator.run(request, device: idle, progress: { _, _ in }); XCTFail("Expected unavailable device") }
        catch let error as OperationError { XCTAssertEqual(error.category, .deviceUnavailable) }
        catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(builder.buildCount, 0)
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.message, "The selected iPhone is unavailable.")
        let path = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(log.contains("Stage: validating"))
        XCTAssertTrue(log.contains("Error category: inventory"))
        XCTAssertTrue(log.contains("xcrun devicectl device info apps"))
    }

    func testLaunchFailureAfterInstallRecordsProvenance() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 1_000_000_000)
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: oldExpiry)
        await devices.configureLaunchCommandFailure(DeviceServiceCommandFailure(diagnostic: "locked", output: nil, summary: .unavailable, category: .launch))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail() } catch { }
        let snapshot = try await library.load(); let record = try XCTUnwrap(snapshot.projects.first?.lastInstallation)
        XCTAssertEqual(record.artifactSHA256, "abc123"); XCTAssertEqual(record.embeddedProfileExpiry, Date(timeIntervalSince1970: 2_000_000_000))
        XCTAssertEqual(snapshot.lastOperation?.stage, .failed); XCTAssertEqual(snapshot.lastOperation?.message, "The app installed but could not be opened.")
        XCTAssertNotNil(snapshot.lastOperation?.failureLogPath)
        let recovery = await coordinator.recovery(for: request.operationID)
        XCTAssertNil(recovery)
    }

    func testInventoryFailureAfterInstallRecordsProvenance() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 1_000_000_000)
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: oldExpiry)
        await devices.configure(queries: [[]], failing: [1])
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail() } catch { }
        let snapshot = try await library.load(); XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "abc123")
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.embeddedProfileExpiry, Date(timeIntervalSince1970: 2_000_000_000))
        XCTAssertEqual(snapshot.lastOperation?.stage, .failed)
    }

    func testCancellationAfterInstallRecordsProvenanceDuringVerificationAndLaunch() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 1_000_000_000)
        for duringLaunch in [false, true] {
            let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: oldExpiry)
            let gate = AsyncGate()
            await devices.configure(queries: [[DeviceApp(bundleID: "example.app")]])
            if duringLaunch { await devices.suspendLaunch(on: gate) } else { await devices.suspendQuery(1, on: gate) }
            let task = Task { try await coordinator.run(request, device: testDevice, progress: { _, _ in }) }
            let entered = await gate.waitUntilEntered()
            XCTAssertTrue(entered)
            await coordinator.cancel(operationID: request.operationID)
            await gate.release()
            do { _ = try await task.value; XCTFail() } catch is CancellationError { } catch { XCTFail("Unexpected error: \(error)") }
            let snapshot = try await library.load()
            XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "abc123")
            XCTAssertEqual(snapshot.projects.first?.lastInstallation?.embeddedProfileExpiry, Date(timeIntervalSince1970: 2_000_000_000))
            XCTAssertEqual(snapshot.lastOperation?.stage, .cancelled)
            XCTAssertEqual(snapshot.lastOperation?.message, "Operation cancelled after the app was installed.")
        }
    }

    func testCancellationDuringVerificationKeepsPreviousRecordWhenAppIsAbsent() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 1_000_000_000)
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: oldExpiry)
        let gate = AsyncGate()
        await devices.configure(queries: [[]])
        await devices.suspendQuery(1, on: gate)
        let task = Task { try await coordinator.run(request, device: testDevice, progress: { _, _ in }) }
        let entered = await gate.waitUntilEntered()
        XCTAssertTrue(entered)
        await coordinator.cancel(operationID: request.operationID)
        await gate.release()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Unexpected error: \(error)") }
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "old")
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.embeddedProfileExpiry, oldExpiry)
        XCTAssertEqual(snapshot.lastOperation?.stage, .cancelled)
        XCTAssertEqual(snapshot.lastOperation?.message, "Operation cancelled; no later stage was started.")
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1)
        XCTAssertEqual(counts.1, 0)
    }

    func testInstallFailureIdentityMismatchAndCancellationBeforeInstallPreservePreviousRecord() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 1_000_000_000)
        for mode in 0..<3 {
            let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: mode == 2), previousExpiry: oldExpiry, failInstall: mode == 0, mismatchIdentity: mode == 1)
            if mode == 2 { await coordinator.cancel(operationID: request.operationID) }
            do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail() } catch { }
            let snapshot = try await library.load()
            XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "old")
            XCTAssertEqual(snapshot.projects.first?.lastInstallation?.embeddedProfileExpiry, oldExpiry)
            XCTAssertEqual(snapshot.lastOperation?.stage, mode == 2 ? .cancelled : .failed)
            if mode == 2 {
                XCTAssertEqual(snapshot.lastOperation?.message, "Operation cancelled; no later stage was started.")
                let counts = await devices.counts()
                XCTAssertEqual(counts.0, 0)
            }
        }
    }

    func testIdleTunnelAllowsConfirmedRemovalAndRetry() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let target = DeviceApp(bundleID: "com.example.fixture")
        let other = DeviceApp(bundleID: "com.example.other")
        let idle = DeviceSelection(id: testDevice.id, name: testDevice.name, platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .disconnected, transport: "USB", isLocked: false))
        await devices.configure(queries: [[target, other], [target, other], [other]])
        await devices.configureDiscoveries([[testDevice], [idle]])
        do { _ = try await coordinator.run(request, operationKind: .renewAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: idle.id,
            bundleID: target.bundleID, confirmed: true)
        let events = await devices.recordedEvents()
        XCTAssertEqual(events.filter { $0.hasPrefix("remove:") }, ["remove:\(testDevice.id):\(target.bundleID)"])
        let retryAvailable = await coordinator.retryIsAvailable(for: request.operationID)
        XCTAssertTrue(retryAvailable)
    }

    func testUnavailableOrUnobservedDeviceIsRefusedBeforeAnyDeviceChange() async throws {
        let unavailable = DeviceSelection(id: testDevice.id, name: "Fixture", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: .now, connectionState: .unavailable, transport: "USB", isLocked: false))
        let unobserved = DeviceSelection(id: testDevice.id, name: "Fixture", platform: "iOS", pairingState: "paired", lastObservation: nil)
        for invalidDevice in [unavailable, unobserved] {
            do {
                let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: Date(timeIntervalSince1970: 2_000_000_000))
                await devices.configureDiscoveries([[invalidDevice]])
                do { _ = try await coordinator.run(request, device: invalidDevice, progress: { _, _ in }); XCTFail("Expected unavailable device") }
                catch let error as OperationError { if case .deviceUnavailable = error {} else { XCTFail("Unexpected error: \(error)") } }
                catch { XCTFail("Unexpected error: \(error)") }
                let counts = await devices.counts()
                XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
            }
            do {
                let (coordinator, devices, _, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: Date(timeIntervalSince1970: 2_000_000_000))
                await devices.configureDiscoveries([[invalidDevice]])
                let loaded = try await library.load()
                let project = try XCTUnwrap(loaded.projects.first)
                do { try await coordinator.open(project: project, operationID: UUID(), device: invalidDevice) { _, _ in }; XCTFail("Expected unavailable device") }
                catch let error as OperationError { if case .deviceUnavailable = error {} else { XCTFail("Unexpected error: \(error)") } }
                catch { XCTFail("Unexpected error: \(error)") }
                let counts = await devices.counts()
                XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
            }
            do {
                let (coordinator, devices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: Date(timeIntervalSince1970: 2_000_000_000))
                await devices.configureDiscoveries([[invalidDevice]])
                do { try await coordinator.openInstalledApp(bundleID: "example.app", operationID: UUID(), device: invalidDevice) { _, _ in }; XCTFail("Expected unavailable device") }
                catch let error as OperationError { if case .deviceUnavailable = error {} else { XCTFail("Unexpected error: \(error)") } }
                catch { XCTFail("Unexpected error: \(error)") }
                let counts = await devices.counts()
                XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
            }
        }
    }

    func testProjectRemovedDuringRunDoesNotRestoreItWhenLaunchFails() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false))
        let gate = AsyncGate()
        await devices.configure(queries: [[DeviceApp(bundleID: "example.app")]])
        await devices.suspendQuery(1, on: gate)
        await devices.configureLaunchCommandFailure(DeviceServiceCommandFailure(diagnostic: "locked", output: nil, summary: .unavailable, category: .launch))
        let task = Task { try await coordinator.run(request, device: testDevice, progress: { _, _ in }) }
        let entered = await gate.waitUntilEntered()
        XCTAssertTrue(entered)
        _ = try await library.update { $0.projects.removeAll() }
        await gate.release()
        do { _ = try await task.value; XCTFail("Expected launch failure") } catch { }
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.stage, .failed)
        XCTAssertEqual(snapshot.lastOperation?.operationID, request.operationID)
        XCTAssertTrue(snapshot.projects.isEmpty)
    }

    func testSuccessfulInstallSavesProvenanceAndUnchangedExpiryMessage() async throws {
        let oldExpiry = Date(timeIntervalSince1970: 2_000_000_000)
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), previousExpiry: oldExpiry)
        let outcome = try await coordinator.run(request, device: testDevice, progress: { _, _ in })
        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.artifactSHA256, "abc123")
        XCTAssertEqual(snapshot.projects.first?.lastInstallation?.deviceID, testDevice.id)
        XCTAssertTrue(outcome.result.message.contains("unchanged"))
        XCTAssertEqual(outcome.result.projectID, request.project.id)
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 1); XCTAssertEqual(counts.2, 0)
    }

    func testUnmanagedAppOpenRequiresFreshInventoryPresence() async throws {
        let (coordinator, devices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        await devices.configure(queries: [[]])
        do {
            try await coordinator.openInstalledApp(bundleID: "outside.app", operationID: UUID(), device: testDevice) { _, _ in }
            XCTFail("Expected app missing from selected device")
        } catch { }
        let absentCounts = await devices.counts()
        XCTAssertEqual(absentCounts.1, 0)

        let (presentCoordinator, presentDevices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        await presentDevices.configure(queries: [[DeviceApp(bundleID: "outside.app")]])
        try await presentCoordinator.openInstalledApp(bundleID: "outside.app", operationID: UUID(), device: testDevice) { _, _ in }
        let presentCounts = await presentDevices.counts()
        XCTAssertEqual(presentCounts.1, 1)
        XCTAssertEqual(presentCounts.0, 0)
    }

    func testCancellingUnmanagedAppOpenDuringInventoryLookupDoesNotLaunch() async throws {
        let (coordinator, devices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        let gate = AsyncGate()
        let operationID = UUID()
        await devices.configure(queries: [[DeviceApp(bundleID: "outside.app")]])
        await devices.suspendQuery(1, on: gate)
        let task = Task {
            try await coordinator.openInstalledApp(bundleID: "outside.app", operationID: operationID,
                                                  device: testDevice) { _, _ in }
        }
        let queryEntered = await gate.waitUntilEntered()
        XCTAssertTrue(queryEntered)
        await coordinator.cancel(operationID: operationID)
        await gate.release()
        do { try await task.value; XCTFail("Expected cancellation") } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.1, 0)
    }

    func testCancellingOpenWhileInventoryFailsReturnsCancellation() async throws {
        let (coordinator, devices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        let gate = AsyncGate()
        let operationID = UUID()
        await devices.configure(queries: [[]], failing: [1])
        await devices.suspendQuery(1, on: gate)
        let task = Task {
            try await coordinator.openInstalledApp(bundleID: "outside.app", operationID: operationID,
                                                  device: testDevice) { _, _ in }
        }
        let queryEntered = await gate.waitUntilEntered()
        XCTAssertTrue(queryEntered)
        await coordinator.cancel(operationID: operationID)
        await gate.release()
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Expected cancellation, got \(error)") }
    }

    func testTypedOpenLaunchFailurePreservesCommandContext() async throws {
        let (coordinator, devices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        await devices.configure(queries: [[DeviceApp(bundleID: "outside.app")]])
        await devices.configureLaunchCommandFailure(DeviceServiceCommandFailure(
            diagnostic: "Launch command was rejected", output: CommandOutput(stdout: "", stderr: "typed launch output", terminationStatus: 74),
            summary: .devicectlDeviceProcessLaunch, category: .launch))
        do {
            try await coordinator.openInstalledApp(bundleID: "outside.app", operationID: UUID(), device: testDevice) { _, _ in }
            XCTFail("Expected typed launch failure")
        } catch let error as OperationError {
            XCTAssertEqual(error.failureCommandSummary, .devicectlDeviceProcessLaunch)
            XCTAssertEqual(error.failureCommandOutput?.terminationStatus, 74)
            XCTAssertEqual(error.diagnostic, "Launch command was rejected")
        }
    }

    func testCancellingUnmanagedOpenDuringLaunchDoesNotReportCompletion() async throws {
        let (coordinator, devices, _, _) = try setup(builder: FakeBuilder(fail: false, hold: false))
        let gate = AsyncGate()
        let operationID = UUID()
        await devices.configure(queries: [[DeviceApp(bundleID: "outside.app")]])
        await devices.suspendLaunch(on: gate)
        let task = Task {
            try await coordinator.openInstalledApp(bundleID: "outside.app", operationID: operationID,
                                                  device: testDevice) { _, _ in }
        }
        let launchEntered = await gate.waitUntilEntered()
        XCTAssertTrue(launchEntered)
        await coordinator.cancel(operationID: operationID)
        await gate.release()
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Expected cancellation, got \(error)") }
    }

    func testInstallFailureDoesNotLaunch() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), failInstall: true)
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected failure") } catch { }
        let counts = await devices.counts()
        XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 0); XCTAssertEqual(counts.2, 0)
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
    }

    func testTypedInstallCommandFailureKeepsCommandSummaryOutputAndStatus() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false), failInstall: true)
        await devices.configureInstallCommandFailure(DeviceServiceCommandFailure(
            diagnostic: "Install command was rejected", output: CommandOutput(stdout: "", stderr: "typed install output", terminationStatus: 73),
            summary: .devicectlDeviceInstallApp, category: .install))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected typed install failure") }
        catch { }
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(log.contains("Command: xcrun devicectl device install app"))
        XCTAssertTrue(log.contains("Exit status: 73"))
        XCTAssertTrue(log.contains("typed install output"))
    }

    func testTypedInstallFailureRedactsExternalProductPathAcrossLineLimit() async throws {
        let productDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("external-custom-products-\(UUID().uuidString)", isDirectory: true)
        let productPath = productDirectory.path
        let productURL = productDirectory.appendingPathComponent("Fixture.app")
        let prefix = String(repeating: "x", count: 1980)
        let diagnostic = "\(prefix)\(productPath)/Symbols/Private.dSYM: Install command was rejected"
        let commandOutput = CommandOutput(stdout: "", stderr: diagnostic, terminationStatus: 73)
        let (coordinator, devices, request, library) = try setup(
            builder: FakeBuilder(fail: false, hold: false, productURL: productURL), failInstall: true)
        await devices.configureInstallCommandFailure(DeviceServiceCommandFailure(
            diagnostic: diagnostic, output: commandOutput, summary: .devicectlDeviceInstallApp, category: .install))
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected typed install failure") }
        catch { }
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(log.contains("Command: xcrun devicectl device install app"))
        XCTAssertTrue(log.contains("Exit status: 73"))
        XCTAssertTrue(log.contains("[redacted path]"))
        XCTAssertFalse(log.contains(productPath))
        XCTAssertFalse(log.contains(productDirectory.lastPathComponent))
        XCTAssertFalse(log.contains("external-custom-products-"))
    }

    func testGenericDiscoveryFailureLogsUnavailableCommand() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false))
        await devices.configureDiscoveryFailure("discovery fixture failed")
        do { _ = try await coordinator.run(request, device: testDevice, progress: { _, _ in }); XCTFail("Expected discovery failure") }
        catch { }
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(log.contains("Error category: operationFailure"))
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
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
        let operationID = UUID()
        do {
            try await coordinator.open(project: project, operationID: operationID, device: testDevice) { stage, _ in
                if stage == .launching { await coordinator.cancel(operationID: operationID) }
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

    func testCancellingDuringRecoveryInventoryReturnsCancellation() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let gate = AsyncGate()
        await devices.configure(queries: [[DeviceApp(bundleID: "com.example.fixture")]])
        await devices.suspendQuery(1, on: gate)
        let task = Task { try await coordinator.run(request, device: testDevice, progress: { _, _ in }) }
        let queryEntered = await gate.waitUntilEntered()
        XCTAssertTrue(queryEntered)
        await coordinator.cancel(operationID: request.operationID)
        await gate.release()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
        catch { XCTFail("Expected cancellation, got \(error)") }

        let snapshot = try await library.load()
        XCTAssertEqual(snapshot.lastOperation?.stage, .cancelled)
        let recovery = await coordinator.recovery(for: request.operationID)
        XCTAssertNil(recovery)
        let events = await devices.recordedEvents()
        XCTAssertFalse(events.contains("launch"))
    }

    func testLimitFailurePersistsBeforeRefreshAndExposesOnlySuccessfulInventory() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        await devices.configure(queries: [[DeviceApp(bundleID: "com.example.fixture")]])
        await devices.assertOnFirstQuery {
            let snapshot = try? await library.load()
            guard snapshot?.lastOperation?.stage == .failed,
                  let logPath = snapshot?.lastOperation?.failureLogPath,
                  let contents = try? String(contentsOfFile: logPath, encoding: .utf8) else { return false }
            return contents.contains("Maximum number of apps for free development has been reached")
        }
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        let recovery = await coordinator.recovery(for: request.operationID)
        let snapshot = try await library.load()
        let events = await devices.recordedEvents()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertEqual(recovery?.apps.map(\.bundleID), ["com.example.fixture"])
        XCTAssertEqual(snapshot.lastOperation?.stage, .failed)
        XCTAssertTrue(log.contains("Operation kind: buildAndInstall"))
        XCTAssertTrue(log.contains("Error category: freeAccountAppLimit"))
        XCTAssertTrue(log.contains("Device name: Fixture iPhone"))
        XCTAssertTrue(log.contains("Device identifier: device-id"))
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertFalse(log.contains(request.projectURL.path))
        XCTAssertFalse(log.contains("-project"))
        XCTAssertEqual(events.suffix(1).first, "query:\(testDevice.id):1")
        let firstQueryAssertionPassed = await devices.firstQueryPassedAssertion()
        XCTAssertEqual(firstQueryAssertionPassed, true)
    }

    func testProcessBackedFreeAccountLimitExposesRecoveryAndLogsSpecializedCategory() async throws {
        let diagnostic = "Maximum number of apps for free development has been reached"
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: diagnostic, processBackedFailure: true))
        await devices.configure(queries: [[DeviceApp(bundleID: "com.example.fixture")]])
        do {
            _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }
            XCTFail("Expected the process-backed build failure")
        } catch { }
        let recovery = await coordinator.recovery(for: request.operationID)
        let snapshot = try await library.load()
        let logPath = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertEqual(recovery?.apps.map(\.bundleID), ["com.example.fixture"])
        XCTAssertTrue(log.contains("Error category: freeAccountAppLimit"))
        XCTAssertTrue(log.contains("Command: xcodebuild"))
        XCTAssertTrue(log.contains(diagnostic))
    }

    func testPostInstallInventoryVerificationFailureLogsInventoryCommandContext() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: false, hold: false))
        await devices.configure(queries: [], failing: [1])
        do {
            _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }
            XCTFail("Expected post-install inventory verification to fail")
        } catch { }
        let snapshot = try await library.load()
        let path = try XCTUnwrap(snapshot.lastOperation?.failureLogPath)
        let log = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(log.contains("Operation kind: buildAndInstall"))
        XCTAssertTrue(log.contains("Stage: verifyingInstallation"))
        XCTAssertTrue(log.contains("Error category: inventory"))
        XCTAssertTrue(log.contains("Device name: Fixture iPhone"))
        XCTAssertTrue(log.contains("Device identifier: device-id"))
        XCTAssertTrue(log.contains("Command: unavailable"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
        XCTAssertFalse(log.contains(request.projectURL.path))
        XCTAssertFalse(log.contains("-project"))
    }

    func testFailedOperationPersistenceExposesNoRecoveryAndDoesNotQueryInventory() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        await library.failResultSave()
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        let recovery = await coordinator.recovery(for: request.operationID)
        let events = await devices.recordedEvents()
        XCTAssertNil(recovery)
        XCTAssertEqual(events.filter { $0.hasPrefix("query:") }.count, 0)
    }

    func testFailedInitialRecoveryQueryPreservesButMarksRecentInventoryStale() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let cached = InstalledApp(bundleID: "com.example.cached", displayName: "Cached fixture")
        let observedAt = Date()
        try await library.update { snapshot in
            snapshot.installedAppsByDeviceID[testDevice.id] = InstalledAppsSnapshot(
                observedAt: observedAt, apps: [cached])
        }
        await devices.configure(queries: [], failing: [1])

        do {
            _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }
            XCTFail("Expected the free-account app-limit failure")
        } catch let error as OperationError {
            XCTAssertEqual(error.category, .freeAccountAppLimit)
            XCTAssertTrue(error.diagnostic?.contains("Maximum number of apps") == true)
        }

        let snapshot = try await library.load()
        let inventory = try XCTUnwrap(snapshot.installedAppsByDeviceID[testDevice.id])
        XCTAssertEqual(inventory.observedAt, observedAt)
        XCTAssertEqual(inventory.apps, [cached])
        XCTAssertEqual(InstalledAppsPolicy.freshness(of: inventory), .stale)
        XCTAssertEqual(snapshot.lastOperation?.stage, .failed)
        XCTAssertNotNil(snapshot.lastOperation?.failureLogPath)
        XCTAssertNotNil(snapshot.lastOperation?.inventoryRefreshFailure)
        let recovery = await coordinator.recovery(for: request.operationID)
        let retryAvailable = await coordinator.retryIsAvailable(for: request.operationID)
        XCTAssertNil(recovery)
        XCTAssertFalse(retryAvailable)
        do {
            _ = try await coordinator.confirmRemoval(operationID: request.operationID,
                currentDeviceID: testDevice.id, bundleID: cached.bundleID, confirmed: true)
            XCTFail("A failed inventory refresh must not enable removal")
        } catch { XCTAssertEqual(error as? InstalledAppRecoveryError, .unavailable) }
    }

    func testFailureLogPersistenceExposesNoRecoveryAndDoesNotQueryInventory() async throws {
        let blockedLogDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("fixture file blocks directory creation".utf8).write(to: blockedLogDirectory)
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"), logDirectory: blockedLogDirectory)
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        let recovery = await coordinator.recovery(for: request.operationID)
        let events = await devices.recordedEvents()
        XCTAssertNil(recovery)
        XCTAssertEqual(events.filter { $0.hasPrefix("query:") }.count, 0)
    }

    func testCancellationDuringRecoveryAwaitedBoundariesPreventsRemovalAndRetry() async throws {
        enum Boundary { case discovery, secondQuery, persistence }
        for boundary in [Boundary.discovery, .secondQuery, .persistence] {
            let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
                failureDetail: "Maximum number of apps for free development has been reached"))
            let app = DeviceApp(bundleID: "com.example.fixture")
            await devices.configure(queries: [[app], [app]])
            do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
            let preparedRecovery = await coordinator.recovery(for: request.operationID)
            XCTAssertNotNil(preparedRecovery)
            let gate = AsyncGate()
            switch boundary {
            case .discovery: await devices.suspendDiscovery(on: gate)
            case .secondQuery: await devices.suspendQuery(2, on: gate)
            case .persistence: await library.suspendNextInventorySave(on: gate)
            }
            let confirmation = Task {
                try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
                    bundleID: app.bundleID, confirmed: true)
            }
            let entered = await gate.waitUntilEntered()
            guard entered else {
                let events = await devices.recordedEvents()
                let recovery = await coordinator.recovery(for: request.operationID)
                XCTFail("Expected operation to reach its gated await; boundary=\(String(describing: boundary)), events=\(events), recovery=\(String(describing: recovery))")
                await gate.release()
                _ = try? await confirmation.value
                continue
            }
            await coordinator.cancel(operationID: request.operationID)
            await gate.release()
            do { _ = try await confirmation.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
            let events = await devices.recordedEvents()
            XCTAssertFalse(events.contains { $0.hasPrefix("remove:") })
            let retryAvailable = await coordinator.retryIsAvailable(for: request.operationID)
            XCTAssertFalse(retryAvailable)
        }
    }

    func testSecondInventoryQueryFailureAbortsBeforeRemovalAndRetry() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let app = DeviceApp(bundleID: "com.example.fixture")
        await devices.configure(queries: [[app]], failing: [2])
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        do { _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
            bundleID: app.bundleID, confirmed: true); XCTFail("Expected second inventory query failure") }
        catch let failure as InstalledAppRecoveryFailure {
            XCTAssertEqual(failure.stage, .beforeRemoval)
            XCTAssertEqual((failure.underlying as? OperationError)?.category, .inventory)
        }
        let events = await devices.recordedEvents()
        let retryAvailable = await coordinator.retryIsAvailable(for: request.operationID)
        XCTAssertFalse(events.contains { $0.hasPrefix("remove:") })
        XCTAssertFalse(retryAvailable)
    }

    @MainActor
    func testLimitRecoveryRequiresConfirmationAndQueriesBeforeExactRemovalThenVerifies() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let picker = DevicePickerViewModel(service: devices)
        await picker.refresh()
        let refreshedDevice = try XCTUnwrap(picker.devices.first)
        XCTAssertEqual(refreshedDevice.lastObservation?.isLocked, false)
        let selected = DeviceApp(bundleID: "com.example.fixture", displayName: "Fixture app")
        let other = DeviceApp(bundleID: "com.example.other")
        await devices.configure(queries: [[selected, other], [selected, other], [other]])
        await devices.configureDiscoveries([[refreshedDevice]])
        do { _ = try await coordinator.run(request, operationKind: .renewAndInstall, device: refreshedDevice) { _, _ in }; XCTFail() } catch { }
        let renewalSnapshot = try await library.load()
        let renewalLogPath = try XCTUnwrap(renewalSnapshot.lastOperation?.failureLogPath)
        let renewalLog = try String(contentsOfFile: renewalLogPath, encoding: .utf8)
        XCTAssertTrue(renewalLog.contains("Operation kind: renewAndInstall"))
        XCTAssertTrue(renewalLog.contains("Error category: freeAccountAppLimit"))
        XCTAssertTrue(renewalLog.contains("Command: unavailable"))
        do {
            _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: refreshedDevice.id,
                bundleID: selected.bundleID, confirmed: false)
            XCTFail("Cancellation must not remove")
        } catch { XCTAssertEqual(error as? InstalledAppRecoveryError, .notConfirmed) }
        let eventsBeforeConfirm = await devices.recordedEvents()
        XCTAssertFalse(eventsBeforeConfirm.contains { $0.hasPrefix("remove:") })
        let updated = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: refreshedDevice.id,
            bundleID: selected.bundleID, confirmed: true)
        XCTAssertEqual(updated.apps.map(\.bundleID), [other.bundleID])
        let retryAvailable = await coordinator.retryIsAvailable(for: request.operationID)
        XCTAssertTrue(retryAvailable)
        let events = await devices.recordedEvents()
        XCTAssertEqual(events.suffix(3), ["query:\(refreshedDevice.id):2", "remove:\(refreshedDevice.id):\(selected.bundleID)", "query:\(refreshedDevice.id):3"])
        do {
            _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
                bundleID: other.bundleID, confirmed: true)
            XCTFail("Only one removal is allowed")
        } catch { XCTAssertEqual(error as? InstalledAppRecoveryError, .unavailable) }
        do {
            _ = try await coordinator.retryInstallation(request, operationID: request.operationID,
                operationKind: .buildAndInstall, device: refreshedDevice, progress: { _, _ in })
            XCTFail("The repeated limit must remain a failed explicit retry")
        } catch { }
        let retryRecovery = await coordinator.recovery(for: request.operationID)
        XCTAssertNil(retryRecovery, "A retry that repeats the limit must not expose another cleanup")
    }

    func testRecoveryRejectsChangedDeviceMissingOrAmbiguousSelectionAndFailedQueries() async throws {
        for (queries, bundle, expected) in [
            ([[DeviceApp(bundleID: "com.example.fixture")]], "com.example.fixture", InstalledAppRecoveryError.appMissingOrAmbiguous),
            ([[DeviceApp(bundleID: "com.example.fixture")], []], "com.example.fixture", .appMissingOrAmbiguous),
            ([[DeviceApp(bundleID: "com.example.fixture"), DeviceApp(bundleID: "com.example.fixture")]], "com.example.fixture", .appMissingOrAmbiguous)
        ] {
            let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
                failureDetail: "Maximum number of apps for free development has been reached"))
            await devices.configure(queries: queries)
            do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
            do { _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
                bundleID: bundle, confirmed: true); XCTFail() }
            catch {
                let recoveryFailure = error as? InstalledAppRecoveryFailure
                if let recoveryFailure { XCTAssertEqual(recoveryFailure.stage, .beforeRemoval) }
                let underlying = recoveryFailure?.underlying as? InstalledAppRecoveryError ?? error as? InstalledAppRecoveryError
                XCTAssertEqual(underlying, expected)
            }
            let removalEvents = await devices.recordedEvents()
            XCTAssertFalse(removalEvents.contains { $0.hasPrefix("remove:") })
        }

        let changed = DeviceSelection(id: "alternate", name: "Other", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: Date(), connectionState: .connected, transport: "USB", isLocked: false))
        let unavailable = DeviceSelection(id: testDevice.id, name: "Fixture", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: Date(), connectionState: .unavailable, transport: "USB", isLocked: false))
        let locked = DeviceSelection(id: testDevice.id, name: "Fixture", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: Date(), connectionState: .connected, transport: "USB", isLocked: true))
        for invalidDevice in [changed, unavailable, locked] {
            let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
                failureDetail: "Maximum number of apps for free development has been reached"))
            await devices.configure(queries: [[DeviceApp(bundleID: "com.example.fixture")]])
            await devices.configureDiscoveries([[testDevice], [invalidDevice]])
            do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
            do { _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
                bundleID: "com.example.fixture", confirmed: true); XCTFail("Invalid device state must stop removal") }
            catch let failure as InstalledAppRecoveryFailure {
                XCTAssertEqual(failure.stage, .beforeRemoval)
                XCTAssertEqual(failure.underlying as? InstalledAppRecoveryError, .deviceChanged)
            }
            let events = await devices.recordedEvents()
            XCTAssertFalse(events.contains { $0.hasPrefix("remove:") })
        }

        let unknownLock = DeviceSelection(id: testDevice.id, name: "Fixture", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: Date(), connectionState: .connected, transport: "USB", isLocked: nil))
        let (unknownLockCoordinator, unknownLockDevices, unknownLockRequest, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let unknownLockApp = DeviceApp(bundleID: "com.example.fixture")
        await unknownLockDevices.configure(queries: [[unknownLockApp], [unknownLockApp], []])
        await unknownLockDevices.configureDiscoveries([[testDevice], [unknownLock]])
        do { _ = try await unknownLockCoordinator.run(unknownLockRequest, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        _ = try await unknownLockCoordinator.confirmRemoval(operationID: unknownLockRequest.operationID, currentDeviceID: testDevice.id,
            bundleID: unknownLockApp.bundleID, confirmed: true)
        let unknownLockRetryAvailable = await unknownLockCoordinator.retryIsAvailable(for: unknownLockRequest.operationID)
        XCTAssertTrue(unknownLockRetryAvailable)

        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        await devices.configure(queries: [], failing: [1])
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        let recovery = await coordinator.recovery(for: request.operationID)
        XCTAssertNil(recovery)
    }

    func testRemovalFailureOrUnverifiedRemovalCannotEnableRetry() async throws {
        let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        let app = DeviceApp(bundleID: "com.example.fixture")
        await devices.configure(queries: [[app], [app]], removeFails: true)
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        do { _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
            bundleID: app.bundleID, confirmed: true); XCTFail() } catch { }
        let retryAvailable = await coordinator.retryIsAvailable(for: request.operationID)
        XCTAssertFalse(retryAvailable)
        let snapshot = try await library.load()
        let inventory = snapshot.installedAppsByDeviceID[testDevice.id]
        XCTAssertEqual(inventory?.apps.map(\.bundleID), [app.bundleID])
        XCTAssertEqual(InstalledAppsPolicy.freshness(of: inventory), .stale)
    }

    func testCancellationBeforeConfirmationDisablesRecoveryWithoutRemoval() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        await devices.configure(queries: [[DeviceApp(bundleID: "com.example.fixture")]])
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        await coordinator.cancel(operationID: request.operationID)
        do { _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
            bundleID: "com.example.fixture", confirmed: true); XCTFail() }
        catch { XCTAssertTrue(error is CancellationError) }
        let events = await devices.recordedEvents()
        let recovery = await coordinator.recovery(for: request.operationID)
        XCTAssertFalse(events.contains { $0.hasPrefix("remove:") })
        XCTAssertNil(recovery)
    }

    func testCancellationBeforeRetryStopsWithoutInstalling() async throws {
        let (coordinator, devices, request, _) = try setup(builder: FakeBuilder(fail: true, hold: false,
            failureDetail: "Maximum number of apps for free development has been reached"))
        await devices.configure(queries: [[DeviceApp(bundleID: "com.example.fixture")]])
        do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
        await coordinator.cancel(operationID: request.operationID)
        do {
            _ = try await coordinator.retryInstallation(request, operationID: request.operationID,
                operationKind: .buildAndInstall, device: testDevice, progress: { _, _ in })
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        let events = await devices.recordedEvents()
        XCTAssertFalse(events.contains { $0.hasPrefix("install:") })
    }

    func testFailedPostRemovalQueryAndSuccessfulCommandStillListingAppMarkInventoryStale() async throws {
        let app = DeviceApp(bundleID: "com.example.fixture")
        for (queries, failures) in [([[app], [app]], Set([3])), ([[app], [app], [app]], Set<Int>())] {
            let (coordinator, devices, request, library) = try setup(builder: FakeBuilder(fail: true, hold: false,
                failureDetail: "Maximum number of apps for free development has been reached"))
            await devices.configure(queries: queries, failing: failures)
            do { _ = try await coordinator.run(request, operationKind: .buildAndInstall, device: testDevice) { _, _ in }; XCTFail() } catch { }
            do { _ = try await coordinator.confirmRemoval(operationID: request.operationID, currentDeviceID: testDevice.id,
                bundleID: app.bundleID, confirmed: true); XCTFail() } catch { }
            let snapshot = try await library.load()
            let inventory = snapshot.installedAppsByDeviceID[testDevice.id]
            XCTAssertEqual(inventory?.observedAt == nil ? nil : inventory?.apps.first?.bundleID, app.bundleID)
            XCTAssertEqual(InstalledAppsPolicy.freshness(of: inventory), .stale)
            let retry = await coordinator.retryIsAvailable(for: request.operationID)
            XCTAssertFalse(retry)
        }
    }

    private func setup(builder: any AppBuilding, previousExpiry: Date? = nil, failInstall: Bool = false,
                       mismatchIdentity: Bool = false, logDirectory: URL? = nil,
                       artifactInspector: (any ArtifactInspector)? = nil) throws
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
        let resolvedLogDirectory = logDirectory ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let coordinator = BuildCoordinator(library: library, deviceService: devices, builder: builder,
            artifactInspector: artifactInspector ?? FakeArtifactInspector(), logStore: FailureLogStore(directoryURL: resolvedLogDirectory))
        let request = BuildRequest(project: project, projectURL: projectURL,
            derivedDataURL: BuildCoordinator.derivedDataDirectory(for: project), destinationDeviceID: testDevice.id)
        return (coordinator, devices, request, library)
    }
}

private let testDevice = DeviceSelection(id: "device-id", name: "Fixture iPhone", platform: "iOS", pairingState: "paired",
    lastObservation: DeviceObservation(observedAt: Date(), connectionState: .connected, transport: "USB", isLocked: false))
