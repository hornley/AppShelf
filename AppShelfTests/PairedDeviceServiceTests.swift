import XCTest
@testable import AppShelf

final class PairedDeviceServiceTests: XCTestCase {
    func testLaunchModeDetectsHostedTests() {
        XCTAssertEqual(AppLaunchMode.resolve(environment: [:]), .normal)
        XCTAssertEqual(AppLaunchMode.resolve(environment: ["XCTestFixture": "1"]), .testHost)
        XCTAssertEqual(AppShelfEntry.launchMode, .testHost)
    }

    func testTunnelStatesMapCaseInsensitively() async throws {
        for (tunnel, expected) in [("CoNnEcTeD", DeviceConnectionState.connected), ("disconnected", .disconnected), ("UNAVAILABLE", .unavailable), ("unknown", .disconnected)] {
            let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: envelope(device(platform: "iOS", paired: "paired", tunnel: tunnel))))
            let devices = try await service.discoverPairedDevices()
            XCTAssertEqual(devices.first?.lastObservation?.connectionState, expected)
        }
    }

    func testParsesPairedConnectedIOSAndReportedTransport() async throws {
        let runner = FixtureCommandRunner(json: envelope(device(name: "Fixture iPhone", platform: "iOS", paired: "paired", tunnel: "connected", transport: "localNetwork")))
        let service = PairedDeviceService(commandRunner: runner)

        let devices = try await service.discoverPairedDevices()

        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices[0].id, "device-exact-id")
        XCTAssertEqual(devices[0].name, "Fixture iPhone")
        XCTAssertEqual(devices[0].lastObservation?.connectionState, .connected)
        XCTAssertEqual(devices[0].lastObservation?.transport, "localNetwork")
        XCTAssertEqual(runner.requests.first?.arguments.prefix(3), ["devicectl", "list", "devices"])
    }

    func testPairedDisconnectedRemainsSelectable() async throws {
        let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: envelope(device(platform: "iOS", paired: "paired", tunnel: "disconnected"))))
        let devices = try await service.discoverPairedDevices()
        XCTAssertEqual(devices.map(\.id), ["device-exact-id"])
        XCTAssertEqual(devices[0].lastObservation?.connectionState, .disconnected)
    }

    func testUnsupportedPlatformAndUnpairedDeviceAreExcluded() async throws {
        let json = envelope(device(platform: "macOS", paired: "paired", tunnel: "connected"), device(platform: "iOS", paired: "unpaired", tunnel: "connected"))
        let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: json))
        let devices = try await service.discoverPairedDevices()
        XCTAssertTrue(devices.isEmpty)
    }

    func testMissingRequiredFieldsFailsInsteadOfCreatingUnselectableRecord() async throws {
        let json = #"{"info":{"outcome":"success"},"result":{"devices":[{"identifier":"id"}]}}"#
        let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: json))
        do { _ = try await service.discoverPairedDevices(); XCTFail("Expected missing-field error") }
        catch let error as DeviceServiceCommandFailure { XCTAssertEqual(error.output?.terminationStatus, 0); XCTAssertEqual(error.summary, .devicectlListDevices); XCTAssertEqual(error.category, .deviceDiscovery) }
    }

    @MainActor
    func testRunnerStartupFailureUsesUnavailableProcessContextAndRedactsTemporaryPath() async throws {
        let runner = ThrowingCommandRunner()
        let service = PairedDeviceService(commandRunner: runner)

        do {
            _ = try await service.discoverPairedDevices()
            XCTFail("Expected runner startup failure")
        } catch let error as DeviceServiceCommandFailure {
            XCTAssertNil(error.output)
            XCTAssertEqual(error.summary, .unavailable)
            XCTAssertEqual(error.category, .deviceDiscovery)
            XCTAssertEqual(error.sensitivePaths.count, 1)
            XCTAssertEqual(error.asOperationError(category: .inventory).failureCommandSummary, .unavailable)
            XCTAssertNil(error.asOperationError(category: .inventory).failureCommandOutput)
            XCTAssertEqual(error.asOperationError(category: .inventory).failureSensitivePaths, error.sensitivePaths)
            let logURL = try FailureLogStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
                .save(operationID: UUID(), stage: .validating, message: "Discovery failed",
                      diagnostic: error.diagnostic,
                      context: FailureLogContext(operationKind: .deviceDiscovery, category: .deviceDiscovery,
                                                 commandSummary: error.summary, sensitivePaths: error.sensitivePaths))
            let contents = try String(contentsOf: logURL, encoding: .utf8)
            XCTAssertTrue(contents.contains("Command: unavailable"))
            XCTAssertTrue(contents.contains("Exit status: unavailable"))
            XCTAssertFalse(contents.contains(try XCTUnwrap(error.sensitivePaths.first)))
        }

        let device = DeviceSelection(id: "fixture-id", name: "Fixture iPhone", platform: "iOS", pairingState: "paired")
        let model = await MainActor.run { DevicePickerViewModel(service: PairedDeviceService(commandRunner: ThrowingCommandRunner()), devices: [device], selectedDeviceID: device.id) }
        await model.refresh(now: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(model.refreshFailureCommandSummary, .unavailable)
        XCTAssertNil(model.refreshFailureCommandOutput)
        XCTAssertEqual(model.selectedDevice?.id, device.id)
    }

    func testMalformedJSONAndToolUnavailableAreActionable() async throws {
        let malformed = PairedDeviceService(commandRunner: FixtureCommandRunner(json: "{"))
        do { _ = try await malformed.discoverPairedDevices(); XCTFail("Expected malformed JSON") }
        catch let error as DeviceServiceCommandFailure { XCTAssertEqual(error.output?.terminationStatus, 0); XCTAssertEqual(error.summary, .devicectlListDevices) }

        let unavailable = PairedDeviceService(commandRunner: FixtureCommandRunner(status: 127, stderr: "xcrun: not found"))
        do { _ = try await unavailable.discoverPairedDevices(); XCTFail("Expected unavailable tool") }
        catch let error as DeviceServiceCommandFailure {
            XCTAssertEqual(error.output?.terminationStatus, 127)
            XCTAssertEqual(error.summary, .devicectlListDevices)
        }
    }

    func testTemporaryJSONPathInStderrIsRedactedFromFailureLogAndCarriesFixedContext() async throws {
        let runner = FixtureCommandRunner(status: 7, stderr: "devicectl diagnostic at $OUTPUT_PATH")
        let service = PairedDeviceService(commandRunner: runner)
        do {
            _ = try await service.discoverPairedDevices()
            XCTFail("Expected devicectl failure")
        } catch let failure as DeviceServiceCommandFailure {
            XCTAssertEqual(failure.output?.terminationStatus, 7)
            XCTAssertEqual(failure.summary, .devicectlListDevices)
            XCTAssertEqual(failure.sensitivePaths, runner.outputPaths)
            let logURL = try FailureLogStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
                .save(operationID: UUID(), stage: .validating, message: "Discovery failed",
                      commandOutput: failure.output, diagnostic: failure.diagnostic,
                      context: FailureLogContext(operationKind: .deviceDiscovery, category: .deviceDiscovery,
                                                 commandSummary: failure.summary, sensitivePaths: failure.sensitivePaths))
            let contents = try String(contentsOf: logURL, encoding: .utf8)
            XCTAssertFalse(contents.contains(try XCTUnwrap(runner.outputPaths.first)))
            XCTAssertTrue(contents.contains("devicectl diagnostic at [redacted path]"))
            XCTAssertTrue(contents.contains("Exit status: 7"))
        }
    }

    func testFailureEnvelopeIsNotTreatedAsEmptyDeviceList() async throws {
        let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: #"{"info":{"outcome":"failure"},"error":{"message":"Pair the device in Xcode."}}"#))
        do { _ = try await service.discoverPairedDevices(); XCTFail("Expected command failure") }
        catch let error as DeviceServiceCommandFailure { XCTAssertEqual(error.output?.terminationStatus, 0); XCTAssertTrue(error.diagnostic.contains("Pair the device")) }
    }

    func testDeviceIDIsPassedExactlyToAppsInstallAndLaunchCommands() async throws {
        let runner = FixtureCommandRunner(json: #"{"info":{"outcome":"success"},"result":{"apps":[]}}"#)
        let service = PairedDeviceService(commandRunner: runner)
        let exactID = "00000000-0000-0000-0000-000000000001"
        _ = try await service.listApps(deviceID: exactID)
        try await service.install(appURL: URL(fileURLWithPath: "/tmp/Build Output/My App.app"), deviceID: exactID)
        try await service.launch(bundleID: "com.example.sample", deviceID: exactID)

        XCTAssertEqual(runner.requests[0].arguments, ["devicectl", "device", "info", "apps", "--device", exactID, "--json-output", runner.outputPaths[0]])
        XCTAssertEqual(runner.requests[1].arguments, ["devicectl", "device", "install", "app", "--device", exactID, "/tmp/Build Output/My App.app", "--json-output", runner.outputPaths[1]])
        XCTAssertEqual(runner.requests[2].arguments, ["devicectl", "device", "process", "launch", "--device", exactID, "com.example.sample", "--json-output", runner.outputPaths[2]])
    }

    func testInstalledAppsParseBundleIDAndAvailableDisplayMetadata() async throws {
        let response = #"{"info":{"outcome":"success"},"result":{"apps":[{"bundleIdentifier":"com.example.reader","displayName":"Fixture Reader","version":"2.4.1","appType":"User","isRemovable":true},{"bundleID":"com.example.legacy","name":"Legacy App","shortVersion":"1.0"}]}}"#
        let runner = FixtureCommandRunner(json: response)
        let service = PairedDeviceService(commandRunner: runner)

        let apps = try await service.listApps(deviceID: "device-fixture-42")

        XCTAssertEqual(apps.count, 2)
        XCTAssertEqual(apps[0].bundleID, "com.example.reader")
        XCTAssertEqual(apps[0].displayName, "Fixture Reader")
        XCTAssertEqual(apps[0].version, "2.4.1")
        XCTAssertEqual(apps[0].metadata?["appType"], "User")
        XCTAssertEqual(apps[0].metadata?["isRemovable"], "1")
        XCTAssertEqual(apps[1].bundleID, "com.example.legacy")
        XCTAssertEqual(apps[1].displayName, "Legacy App")
        XCTAssertEqual(apps[1].version, "1.0")
    }

    func testInstalledAppsRejectMalformedAndIncompleteResults() async throws {
        let responses = ["{", #"{"info":{"outcome":"success"},"result":{}}"#,
                         #"{"info":{"outcome":"success"},"result":{"apps":[{"displayName":"No bundle ID"}]}}"#]
        for response in responses {
            let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: response))
            do {
                _ = try await service.listApps(deviceID: "device-fixture")
                XCTFail("Expected invalid installed-app response")
            } catch let error as DeviceServiceCommandFailure {
                XCTAssertEqual(error.output?.terminationStatus, 0)
                XCTAssertEqual(error.summary, .devicectlDeviceInfoApps)
                XCTAssertEqual(error.category, .inventory)
            }
        }
    }

    func testRemovalUsesExactDeviceAndBundleIdentifier() async throws {
        let runner = FixtureCommandRunner(json: #"{"info":{"outcome":"success"},"result":{}}"#)
        let service = PairedDeviceService(commandRunner: runner)
        let deviceID = "00000000-0000-0000-0000-000000000042"
        let bundleID = "com.example.selected-app"

        try await service.removeApp(bundleID: bundleID, deviceID: deviceID)

        XCTAssertEqual(runner.requests[0].arguments,
                       ["devicectl", "device", "uninstall", "app", "--device", deviceID,
                        bundleID, "--json-output", runner.outputPaths[0]])
    }

    func testRemovalRejectsMissingTargetAndCommandFailure() async throws {
        let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: #"{"info":{"outcome":"success"},"result":{}}"#))
        do {
            try await service.removeApp(bundleID: "", deviceID: "device-fixture")
            XCTFail("Expected empty bundle identifier to be rejected")
        } catch let error as DeviceServiceError {
            guard case .invalidResponse = error else { return XCTFail("Unexpected error: \(error)") }
        }

        let failing = PairedDeviceService(commandRunner: FixtureCommandRunner(status: 1, stderr: "password=fixture-secret"))
        do {
            try await failing.removeApp(bundleID: "com.example.selected-app", deviceID: "device-fixture")
            XCTFail("Expected command failure")
        } catch let error as DeviceServiceCommandFailure {
            XCTAssertEqual(error.output?.terminationStatus, 1)
            XCTAssertEqual(error.summary, .devicectlDeviceUninstallApp)
            XCTAssertTrue(error.diagnostic.contains("fixture-secret"))
            let logURL = try FailureLogStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
                .save(operationID: UUID(), stage: .validating, message: "Removal failed",
                      commandOutput: error.output, diagnostic: error.diagnostic,
                      context: FailureLogContext(operationKind: .buildAndInstall, category: .removal,
                                                 commandSummary: error.summary, sensitivePaths: error.sensitivePaths))
            let contents = try String(contentsOf: logURL, encoding: .utf8)
            XCTAssertFalse(contents.contains("fixture-secret"))
            XCTAssertTrue(contents.contains("[redacted credential-bearing diagnostic]"))
        }
    }

    func testRemovalRejectsUnsuccessfulStructuredOutcome() async throws {
        let response = #"{"info":{"outcome":"failure"},"error":{"message":"password=fixture-secret"}}"#
        let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: response))
        do {
            try await service.removeApp(bundleID: "com.example.selected-app", deviceID: "device-fixture")
            XCTFail("Expected unsuccessful outcome to be rejected")
        } catch let error as DeviceServiceCommandFailure {
            XCTAssertEqual(error.output?.terminationStatus, 0)
            XCTAssertTrue(error.diagnostic.contains("fixture-secret"))
            let logURL = try FailureLogStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
                .save(operationID: UUID(), stage: .validating, message: "Removal failed",
                      commandOutput: error.output, diagnostic: error.diagnostic,
                      context: FailureLogContext(operationKind: .buildAndInstall, category: .removal,
                                                 commandSummary: error.summary, sensitivePaths: error.sensitivePaths))
            let contents = try String(contentsOf: logURL, encoding: .utf8)
            XCTAssertFalse(contents.contains("fixture-secret"))
            XCTAssertTrue(contents.contains("[redacted credential-bearing diagnostic]"))
        }
    }

    func testInstallAndLaunchRequireSuccessfulStructuredOutcome() async throws {
        let exactID = "device-exact-id"
        let app = URL(fileURLWithPath: "/tmp/App.app")
        let failure = #"{"info":{"outcome":"failure"},"error":{"message":"Device is locked."}}"#
        for action in 0..<2 {
            let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: failure))
            do {
                if action == 0 { try await service.install(appURL: app, deviceID: exactID) }
                else { try await service.launch(bundleID: "com.example.app", deviceID: exactID) }
                XCTFail("Expected failure outcome to be rejected")
            } catch let error as DeviceServiceCommandFailure {
                XCTAssertEqual(error.output?.terminationStatus, 0)
                XCTAssertTrue(error.diagnostic.contains("Device is locked"))
            }
        }

        for action in 0..<2 {
            let service = PairedDeviceService(commandRunner: FixtureCommandRunner(json: "{"))
            do {
                if action == 0 { try await service.install(appURL: app, deviceID: exactID) }
                else { try await service.launch(bundleID: "com.example.app", deviceID: exactID) }
                XCTFail("Expected malformed mutation response to be rejected")
            } catch let error as DeviceServiceCommandFailure {
                XCTAssertEqual(error.output?.terminationStatus, 0)
                XCTAssertEqual(error.summary, action == 0 ? .devicectlDeviceInstallApp : .devicectlDeviceProcessLaunch)
            }
        }
    }

    @MainActor
    func testRefreshErrorKeepsLastObservationAndTimestampStale() async {
        let observedAt = Date(timeIntervalSince1970: 100)
        let device = DeviceSelection(id: "exact", name: "Phone", platform: "iOS", pairingState: "paired", lastObservation: DeviceObservation(observedAt: observedAt, connectionState: .connected, transport: "localNetwork"))
        let now = Date(timeIntervalSince1970: 200)
        let model = DevicePickerViewModel(service: FailingDeviceService(), devices: [device], selectedDeviceID: "exact")
        await model.refresh(now: now)
        XCTAssertEqual(model.selectedDevice?.lastObservation?.observedAt, observedAt)
        XCTAssertEqual(model.selectedDevice?.lastObservation?.connectionState, .connected)
        XCTAssertEqual(model.refreshErrorAt, now)
        XCTAssertNotNil(model.refreshError)
        XCTAssertEqual(model.refreshFailureCommandSummary, .devicectlListDevices)
    }

    @MainActor
    func testRefreshCancellationDoesNotPublishDiscoveryFailureOrChangeLastObservation() async {
        let observedAt = Date(timeIntervalSince1970: 100)
        let device = DeviceSelection(id: "exact", name: "Phone", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: observedAt, connectionState: .connected, transport: "USB"))
        let model = DevicePickerViewModel(service: CancellingDeviceService(), devices: [device], selectedDeviceID: device.id)

        await model.refresh(now: Date(timeIntervalSince1970: 200))

        XCTAssertEqual(model.selectedDevice?.lastObservation?.observedAt, observedAt)
        XCTAssertEqual(model.selectedDevice?.lastObservation?.connectionState, .connected)
        XCTAssertEqual(model.selectedDevice?.lastObservation?.transport, "USB")
        XCTAssertNil(model.refreshError)
        XCTAssertNil(model.refreshErrorAt)
        XCTAssertNil(model.refreshFailureCommandSummary)
    }

    @MainActor
    func testSuccessfulRefreshPreservesReportedUnlockedState() async {
        let device = DeviceSelection(id: "exact", name: "Phone", platform: "iOS", pairingState: "paired",
            lastObservation: DeviceObservation(observedAt: Date(timeIntervalSince1970: 100),
                connectionState: .connected, transport: "USB", isLocked: false))
        let model = DevicePickerViewModel(service: ReturningDeviceService(device: device))

        await model.refresh(now: Date(timeIntervalSince1970: 200))

        XCTAssertNil(model.selectedDeviceID)
        XCTAssertEqual(model.devices.first?.lastObservation?.observedAt, Date(timeIntervalSince1970: 200))
        XCTAssertEqual(model.devices.first?.lastObservation?.connectionState, .connected)
        XCTAssertEqual(model.devices.first?.lastObservation?.transport, "USB")
        XCTAssertEqual(model.devices.first?.lastObservation?.isLocked, false)
    }

    private func envelope(_ devices: String...) -> String {
        let parsed = devices.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
        return jsonString(["info": ["outcome": "success"], "result": ["devices": parsed]])
    }

    private func device(name: String = "Phone", platform: String, paired: String, tunnel: String, transport: String? = nil) -> String {
        var connection = ["pairingState": paired, "tunnelState": tunnel]
        if let transport { connection["transportType"] = transport }
        return jsonString(["identifier": "device-exact-id", "deviceProperties": ["name": name], "hardwareProperties": ["platform": platform], "connectionProperties": connection])
    }

    private func jsonString(_ object: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return String(decoding: data, as: UTF8.self)
    }
}

private final class FixtureCommandRunner: CommandRunning, @unchecked Sendable {
    private let json: String
    private let status: Int32
    private let stderr: String
    private let lock = NSLock()
    private var storedRequests: [CommandRequest] = []
    private var storedOutputPaths: [String] = []

    init(json: String = "", status: Int32 = 0, stderr: String = "") { self.json = json; self.status = status; self.stderr = stderr }
    var requests: [CommandRequest] { lock.withLock { storedRequests } }
    var outputPaths: [String] { lock.withLock { storedOutputPaths } }

    func run(_ request: CommandRequest) async throws -> CommandOutput {
        lock.withLock {
            storedRequests.append(request)
            if let index = request.arguments.firstIndex(of: "--json-output"), request.arguments.indices.contains(index + 1) {
                let path = request.arguments[index + 1]
                storedOutputPaths.append(path)
                try? Data(json.utf8).write(to: URL(fileURLWithPath: path))
            }
        }
        let outputPath = lock.withLock { storedOutputPaths.last }
        return CommandOutput(stdout: "", stderr: stderr.replacingOccurrences(of: "$OUTPUT_PATH", with: outputPath ?? ""), terminationStatus: status)
    }
}

private struct FailingDeviceService: DeviceService {
    func discoverPairedDevices() async throws -> [DeviceSelection] {
        throw DeviceServiceCommandFailure(diagnostic: "Reconnect in Xcode.",
            output: CommandOutput(stdout: "", stderr: "Reconnect in Xcode.", terminationStatus: 1),
            summary: .devicectlListDevices, category: .deviceDiscovery)
    }
    func listApps(deviceID: String) async throws -> [DeviceApp] { [] }
    func install(appURL: URL, deviceID: String) async throws {}
    func launch(bundleID: String, deviceID: String) async throws {}
}

private struct ReturningDeviceService: DeviceService {
    let device: DeviceSelection
    func discoverPairedDevices() async throws -> [DeviceSelection] { [device] }
    func listApps(deviceID: String) async throws -> [DeviceApp] { [] }
    func removeApp(bundleID: String, deviceID: String) async throws {}
    func install(appURL: URL, deviceID: String) async throws {}
    func launch(bundleID: String, deviceID: String) async throws {}
}

private struct CancellingDeviceService: DeviceService {
    func discoverPairedDevices() async throws -> [DeviceSelection] { throw CancellationError() }
    func listApps(deviceID: String) async throws -> [DeviceApp] { [] }
    func removeApp(bundleID: String, deviceID: String) async throws {}
    func install(appURL: URL, deviceID: String) async throws {}
    func launch(bundleID: String, deviceID: String) async throws {}
}

private enum FixtureRunnerError: LocalizedError {
    case startupFailed(String)
    var errorDescription: String? {
        if case .startupFailed(let outputPath) = self { return "Fixture process could not start for \(outputPath)." }
        return nil
    }
}

private struct ThrowingCommandRunner: CommandRunning {
    func run(_ request: CommandRequest) async throws -> CommandOutput {
        let outputPath = request.arguments.firstIndex(of: "--json-output")
            .flatMap { request.arguments.indices.contains($0 + 1) ? request.arguments[$0 + 1] : nil } ?? "unavailable"
        throw FixtureRunnerError.startupFailed(outputPath)
    }
}
