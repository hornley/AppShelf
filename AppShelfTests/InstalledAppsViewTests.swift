import XCTest
@testable import AppShelf

final class InstalledAppsViewTests: XCTestCase {
    private let selectedDeviceID = "fixture-device-a"
    private let otherDeviceID = "fixture-device-b"
    private let app = InstalledApp(bundleID: "example.fixture.app", displayName: "Fixture App", version: "1")

    func testInventoryStatusUsesInspectedBundleIDWithoutInstallationProvenance() {
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .current, refreshFailed: false)

        // No InstallationProvenance is supplied: inventory status uses project identity independently.
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID), .installedObserved)
        XCTAssertEqual(observation.status(for: "example.missing.app", selectedDeviceID: selectedDeviceID), .absentObserved)
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: otherDeviceID), .unknown)
    }

    func testStaleInventoryIsLabeledAsLastObservedAndMissingDataIsUnknown() {
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .stale, refreshFailed: true)

        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID), .lastObservedInstalled)
        XCTAssertEqual(observation.status(for: "example.missing.app", selectedDeviceID: selectedDeviceID), .lastObservedAbsent)
        XCTAssertEqual(observation.status(for: nil, selectedDeviceID: selectedDeviceID), .unknown)
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: otherDeviceID), .unknown)
    }

    func testFailedRecoveryRefreshLabelsRecentCachedInventoryAsLastObserved() {
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .current, refreshFailed: true)

        XCTAssertEqual(observation.refreshed(at: .now).label, "Last observed · stale")
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID), .lastObservedInstalled)
        XCTAssertEqual(observation.status(for: "example.missing.app", selectedDeviceID: selectedDeviceID), .lastObservedAbsent)
    }

    @MainActor
    func testInventoryRefreshCancellationPreservesInventoryAndSkipsFailureHandling() async {
        var flow = InstalledAppsRefreshFlow()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let requestID = flow.begin()
        let existingInventory = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                          freshness: .current, refreshFailed: false)
        var inventory: InstalledAppsObservation? = existingInventory
        var alertPresented = false
        let error = CancellationError()

        await flow.handleFailure(error, requestID: requestID,
                                 selectedDeviceID: selectedDeviceID, deviceID: selectedDeviceID) {
            inventory = nil
            alertPresented = true
            _ = try? FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .verifyingInstallation,
                message: "Refresh failed", diagnostic: error.localizedDescription,
                context: FailureLogContext(operationKind: .installedAppsRefresh, category: .inventory,
                                           commandSummary: .devicectlDeviceInfoApps))
        }

        XCTAssertEqual(inventory, existingInventory)
        XCTAssertFalse(alertPresented)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    @MainActor
    func testOlderInventoryRefreshCompletionKeepsNewerSpinnerActive() {
        var flow = InstalledAppsRefreshFlow()

        let olderRequestID = flow.begin()
        let newerRequestID = flow.begin()
        flow.finish(requestID: olderRequestID)

        XCTAssertTrue(flow.isRefreshing)
        XCTAssertTrue(flow.isCurrent(requestID: newerRequestID, selectedDeviceID: selectedDeviceID,
                                      deviceID: selectedDeviceID))
        flow.finish(requestID: newerRequestID)
        XCTAssertFalse(flow.isRefreshing)
    }

    @MainActor
    func testOrdinaryInventoryRefreshErrorRunsAlertAndFailureLogHandling() async throws {
        var flow = InstalledAppsRefreshFlow()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let requestID = flow.begin()
        let error = NSError(domain: "InventoryFixture", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "Inventory query failed."])
        var alertPresented = false
        var savedLogPath: String?

        await flow.handleFailure(error, requestID: requestID,
                                 selectedDeviceID: selectedDeviceID, deviceID: selectedDeviceID) {
            alertPresented = true
            savedLogPath = try? FailureLogStore(directoryURL: directory).save(operationID: UUID(),
                stage: .verifyingInstallation, message: "Refresh failed", diagnostic: error.localizedDescription,
                context: FailureLogContext(operationKind: .installedAppsRefresh, category: .inventory,
                                           commandSummary: .devicectlDeviceInfoApps)).path
        }

        XCTAssertTrue(alertPresented)
        XCTAssertNotNil(savedLogPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedLogPath ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func testRecoveryVerificationContextPreservesDirectDiscoveryFailureCategoryAndUnavailableStatus() throws {
        let device = DeviceSelection(id: "fixture-device", name: "Fixture iPhone", platform: "iOS", pairingState: "paired")
        let failure = DeviceServiceCommandFailure(diagnostic: "Discovery failed.", output: nil,
            summary: .devicectlListDevices, category: .deviceDiscovery)

        let context = LibraryFailureLogContext.recovery(removalFailed: false, device: device, error: failure)

        XCTAssertEqual(context.operationKind, .recoveryVerification)
        XCTAssertEqual(context.category, .deviceDiscovery)
        XCTAssertEqual(context.commandSummary, .devicectlListDevices)
        XCTAssertEqual(context.device?.name, "Fixture iPhone")
        XCTAssertEqual(context.device?.identifier, "fixture-device")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .verifyingInstallation,
            message: "Could not verify.", commandOutput: failure.output, diagnostic: failure.diagnostic, context: context)
        let log = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(log.contains("Operation kind: recoveryVerification"))
        XCTAssertTrue(log.contains("Error category: deviceDiscovery"))
        XCTAssertTrue(log.contains("Command: xcrun devicectl list devices"))
        XCTAssertTrue(log.contains("Device identifier: fixture-device"))
        XCTAssertTrue(log.contains("Exit status: unavailable"))
    }

    func testFreshnessAgesPastTheCurrentWindowWithoutAnotherRefresh() {
        let observedAt = Date(timeIntervalSince1970: 1_000)
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: observedAt,
                                                   freshness: .current, refreshFailed: false)

        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID,
                                          now: observedAt.addingTimeInterval(119)), .installedObserved)
        let staleAtBoundary = observedAt.addingTimeInterval(120)
        let agedObservation = observation.refreshed(at: staleAtBoundary)
        XCTAssertEqual(agedObservation.label, "Last observed · stale")
        XCTAssertFalse(agedObservation.isCurrent)
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID,
                                          now: staleAtBoundary), .lastObservedInstalled)
    }

    func testStaleRecoveryCannotConfirmAgainstALaterOperationOrWithoutPendingRequest() {
        let recoveryOperationID = UUID()
        let laterOperationRequest = BuildRequest(
            operationID: UUID(),
            project: TrustedProject(name: "Fixture", kind: .xcodeProject,
                bookmark: ProjectBookmark(data: Data(), displayPath: "/fixture/Fixture.xcodeproj", isStale: false),
                buildSettings: ProjectBuildSettings(scheme: "Fixture", configuration: "Debug"),
                trustedForBuildScripts: true),
            projectURL: URL(fileURLWithPath: "/fixture/Fixture.xcodeproj"),
            derivedDataURL: URL(fileURLWithPath: "/tmp/AppShelf-Fixture"),
            destinationDeviceID: selectedDeviceID)
        let recovery = InstalledAppRecovery(operationID: recoveryOperationID, deviceID: selectedDeviceID, apps: [app])

        XCTAssertFalse(LibraryView.canConfirmRemoval(recovery: recovery, selectedDeviceID: selectedDeviceID,
                                                     pendingRequest: laterOperationRequest))
        XCTAssertFalse(LibraryView.canConfirmRemoval(recovery: recovery, selectedDeviceID: selectedDeviceID,
                                                     pendingRequest: nil))
        XCTAssertFalse(LibraryView.canConfirmRemoval(recovery: recovery, selectedDeviceID: otherDeviceID,
                                                     pendingRequest: laterOperationRequest))

        var sameOperationRequest = laterOperationRequest
        sameOperationRequest.operationID = recoveryOperationID
        XCTAssertTrue(LibraryView.canConfirmRemoval(recovery: recovery, selectedDeviceID: selectedDeviceID,
                                                    pendingRequest: sameOperationRequest))
        XCTAssertFalse(LibraryView.canConfirmRemoval(recovery: recovery, selectedDeviceID: selectedDeviceID,
                                                     pendingRequest: sameOperationRequest, operationActive: true))
    }

    func testInventoryHidesManagedProjectsAndDuplicateBundleIDs() {
        let apps = [app, InstalledApp(bundleID: app.bundleID, displayName: "Duplicate"),
                    InstalledApp(bundleID: "outside.app", displayName: "Outside")]
        XCTAssertEqual(InstalledAppsView.visibleApps(apps, managedBundleIDs: [app.bundleID]),
                       [InstalledApp(bundleID: "outside.app", displayName: "Outside")])
        XCTAssertEqual(InstalledAppsView.visibleApps(apps, managedBundleIDs: []),
                       [app, InstalledApp(bundleID: "outside.app", displayName: "Outside")])
    }
}
