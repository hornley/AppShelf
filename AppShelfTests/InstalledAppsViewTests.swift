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

    func testLibrarySelectionStateTracksProjectAndInstalledAppSelection() {
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
                                     bookmark: ProjectBookmark(data: Data(), displayPath: "/Fixture.xcodeproj", isStale: false),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        var selection = LibrarySelectionState()

        selection.selectProject(project.id)
        XCTAssertEqual(selection.selectedProjectID, project.id)
        XCTAssertNil(selection.selectedAppBundleID)

        selection.selectApp(app.bundleID, projects: [project])
        XCTAssertEqual(selection.selectedAppBundleID, app.bundleID)
        XCTAssertNil(selection.selectedProjectID)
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

    func testInventoryShowsManagedAppsAndDeduplicatesBundleIDs() {
        let duplicate = InstalledApp(bundleID: app.bundleID, displayName: "Duplicate")
        let outside = InstalledApp(bundleID: "outside.app", displayName: "Outside")

        XCTAssertEqual(InstalledAppsView.visibleApps([app, duplicate, outside]), [app, outside])
    }

    @MainActor
    func testUnavailableDeviceLabelsInventoryAndConnectionObservationsSeparately() {
        let observedAt = Date(timeIntervalSince1970: 1_000)
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: observedAt,
                                                   freshness: .current, refreshFailed: false)
        let device = DeviceSelection(id: selectedDeviceID, name: "Fixture iPhone", platform: "iOS", pairingState: "paired",
                                     lastObservation: DeviceObservation(observedAt: observedAt, connectionState: .unavailable,
                                                                        transport: "usb"))

        XCTAssertEqual(InstalledAppsView.inventoryLabel(observation, device: device, now: observedAt),
                       "Current inventory · connection last observed unavailable")
        XCTAssertEqual(InstalledAppsView.inventoryLabel(observation, device: device, now: observedAt.addingTimeInterval(120)),
                       "Last observed · stale · connection last observed unavailable")
        let idle = DeviceSelection(id: selectedDeviceID, name: "Fixture iPhone", platform: "iOS", pairingState: "paired", lastObservation: DeviceObservation(observedAt: observedAt, connectionState: .disconnected, transport: "usb"))
        XCTAssertEqual(InstalledAppsView.inventoryLabel(observation, device: idle, now: observedAt), "Current")
    }

    @MainActor
    func testConnectedDeviceInventoryLabelAgesAtCurrentWindowBoundary() {
        let observedAt = Date(timeIntervalSince1970: 1_000)
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: observedAt,
                                                   freshness: .current, refreshFailed: false)
        let device = DeviceSelection(id: selectedDeviceID, name: "Fixture iPhone", platform: "iOS", pairingState: "paired",
                                     lastObservation: DeviceObservation(observedAt: observedAt, connectionState: .connected,
                                                                        transport: "usb"))

        XCTAssertEqual(InstalledAppsView.inventoryLabel(observation, device: device, now: observedAt.addingTimeInterval(119)),
                       "Current")
        XCTAssertEqual(InstalledAppsView.inventoryLabel(observation, device: device, now: observedAt.addingTimeInterval(120)),
                       "Last observed · stale")
    }

    func testManagedAppSelectionResolvesProjectInLibraryOrder() {
        let firstID = UUID()
        let secondID = UUID()
        let first = TrustedProject(id: firstID, name: "First", kind: .xcodeProject,
                                   bookmark: ProjectBookmark(data: Data(), displayPath: "/First.xcodeproj", isStale: false),
                                   buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let second = TrustedProject(id: secondID, name: "Second", kind: .xcodeProject,
                                    bookmark: ProjectBookmark(data: Data(), displayPath: "/Second.xcodeproj", isStale: false),
                                    buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let projects = [first, second]
        let identifiers = [firstID: app.bundleID, secondID: app.bundleID]

        var state = LibrarySelectionState()
        state.receiveInspectedIdentities(identifiers, projects: projects)

        XCTAssertEqual(state.matchingProjectID(for: app.bundleID, projects: projects), firstID)
        XCTAssertNil(state.matchingProjectID(for: "outside.app", projects: projects))
    }

    func testManagedAppSelectionResolvesWhenProjectIdentityArrivesLater() {
        let project = makeProject(name: "Fixture")
        var state = LibrarySelectionState()

        state.selectApp(app.bundleID, projects: [project])
        XCTAssertEqual(state.selectedAppBundleID, app.bundleID)
        XCTAssertNil(state.selectedProjectID)

        state.receiveInspectedIdentities([project.id: app.bundleID], projects: [project])
        XCTAssertEqual(state.selectedProjectID, project.id)
    }

    func testDelayedManagedIdentityDoesNotOverrideExplicitProjectSelection() {
        let matchedProject = makeProject(name: "Matched")
        let explicitlySelectedProject = makeProject(name: "Selected")
        var state = LibrarySelectionState()

        state.selectApp(app.bundleID, projects: [matchedProject, explicitlySelectedProject])
        state.selectProject(explicitlySelectedProject.id)
        XCTAssertNil(state.selectedAppBundleID)

        state.receiveInspectedIdentities([matchedProject.id: app.bundleID],
                                         projects: [matchedProject, explicitlySelectedProject])

        XCTAssertEqual(state.selectedProjectID, explicitlySelectedProject.id)
    }

    func testSelectingAppTakesPrecedenceAndRoutesOnlyOnCurrentInspectedIdentity() {
        let project = makeProject(name: "Fixture")
        var state = LibrarySelectionState()
        state.receiveInspectedIdentities([project.id: "different.app"], projects: [project])
        state.selectProject(project.id)

        state.selectApp(app.bundleID, projects: [project])

        XCTAssertEqual(state.selectedAppBundleID, app.bundleID)
        XCTAssertNil(state.selectedProjectID)

        state.receiveInspectedIdentities([project.id: app.bundleID], projects: [project])
        XCTAssertEqual(state.selectedProjectID, project.id)
    }

    func testLastInstallationIdentityDoesNotRouteInstalledAppAsManaged() {
        var project = makeProject(name: "Fixture")
        project.lastInstallation = InstallationProvenance(deviceID: selectedDeviceID, bundleID: app.bundleID,
            artifactSHA256: "digest", embeddedProfileExpiry: nil, installedAt: .now, lastObservedAt: .now)
        var state = LibrarySelectionState()
        state.selectApp(app.bundleID, projects: [project])

        XCTAssertNil(state.selectedProjectID)
        XCTAssertNil(state.matchingProjectID(for: app.bundleID, projects: [project]))
    }

    func testInventoryAndRoutingUseOnlyCurrentInspectedIdentity() {
        var project = makeProject(name: "Fixture")
        project.lastInstallation = InstallationProvenance(deviceID: selectedDeviceID, bundleID: app.bundleID,
            artifactSHA256: "digest", embeddedProfileExpiry: nil, installedAt: .now, lastObservedAt: .now)
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .current, refreshFailed: false)
        var state = LibrarySelectionState()
        state.selectApp(app.bundleID, projects: [project])
        state.receiveInspectedIdentities([:], projects: [project])
        XCTAssertEqual(observation.status(for: state.inspectedIdentities[project.id], selectedDeviceID: selectedDeviceID), .unknown)
        XCTAssertNil(state.selectedProjectID)

        state.receiveInspectedIdentities([project.id: app.bundleID], projects: [project])
        XCTAssertEqual(observation.status(for: state.inspectedIdentities[project.id], selectedDeviceID: selectedDeviceID), .installedObserved)
        XCTAssertEqual(state.selectedProjectID, project.id)

        state.receiveInspectedIdentities([:], projects: [project])
        XCTAssertEqual(observation.status(for: state.inspectedIdentities[project.id], selectedDeviceID: selectedDeviceID), .unknown)
        XCTAssertNil(state.selectedProjectID)
    }

    func testOpenCancellationPersistsWithoutReplacingNewerOperation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let original = OperationResult(operationID: UUID(), stage: .completed, message: "Previous", completedAt: .now, failureLogPath: nil)
        let cancelled = OperationResult(operationID: UUID(), stage: .cancelled, message: "Opening outside.app was cancelled.", completedAt: .now, failureLogPath: nil)
        try await store.save(LibrarySnapshot(lastOperation: original))
        let baseline = try await store.load().lastOperation

        let result = try await OpenResultFinalization.finalize(cancelled, store: store, replacing: baseline)
        let reloaded = try await ProjectLibraryStore(fileURL: file).load().lastOperation
        XCTAssertEqual(result?.operationID, cancelled.operationID)
        XCTAssertEqual(reloaded?.stage, .cancelled)
        XCTAssertEqual(reloaded?.message, cancelled.message)
        XCTAssertNil(reloaded?.projectID)

        let newer = OperationResult(operationID: UUID(), stage: .completed, message: "Newer", completedAt: .now, failureLogPath: nil)
        try await store.save(LibrarySnapshot(lastOperation: newer))
        let staleResult = try await OpenResultFinalization.finalize(cancelled, store: store, replacing: baseline)
        let preserved = try await store.load().lastOperation
        XCTAssertNil(staleResult)
        XCTAssertEqual(preserved?.operationID, newer.operationID)
    }

    func testProjectOpenCancellationKeepsProjectIdentity() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectLibraryStore(fileURL: directory.appendingPathComponent("library.json"))
        let original = OperationResult(operationID: UUID(), stage: .failed, message: "Previous", completedAt: .now, failureLogPath: nil)
        try await store.save(LibrarySnapshot(lastOperation: original))
        let baseline = try await store.load().lastOperation
        let projectID = UUID()
        let cancelled = OperationResult(operationID: UUID(), stage: .cancelled, message: "Cancelled", completedAt: .now, failureLogPath: nil, projectID: projectID)
        _ = try await OpenResultFinalization.finalize(cancelled, store: store, replacing: baseline)
        let saved = try await store.load().lastOperation
        XCTAssertEqual(saved?.operationID, cancelled.operationID)
        XCTAssertEqual(saved?.projectID, projectID)
    }

    func testRetryFinalizationReplacesOnlyItsPendingResult() {
        let operationID = UUID()
        let pending = OperationResult(operationID: operationID, stage: .validating, message: "Retrying installation…", completedAt: .now, failureLogPath: nil)
        let cancelled = OperationResult(operationID: operationID, stage: .cancelled, message: "Cancelled", completedAt: .now, failureLogPath: nil)
        let newer = OperationResult(operationID: UUID(), stage: .completed, message: "Done", completedAt: .now, failureLogPath: nil)
        let failed = OperationResult(operationID: operationID, stage: .failed, message: "Failed", completedAt: .now, failureLogPath: nil)

        XCTAssertEqual(RetryResultFinalization.replacingPending(pending, with: cancelled)?.stage, .cancelled)
        XCTAssertEqual(RetryResultFinalization.replacingPending(newer, with: cancelled)?.operationID, newer.operationID)
        XCTAssertEqual(RetryResultFinalization.replacingPending(failed, with: cancelled)?.stage, .failed)
    }

    func testPreMarkerCancellationPersistsAndKeepsProjectIdentity() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let operationID = UUID()
        let projectID = UUID()
        let original = OperationResult(operationID: operationID, stage: .failed, message: "Install failed",
                                       completedAt: Date(timeIntervalSince1970: 1_000.75), failureLogPath: nil, projectID: projectID)
        let cancelled = OperationResult(operationID: operationID, stage: .cancelled, message: "Cancelled",
                                        completedAt: .now, failureLogPath: nil, projectID: projectID)
        try await store.save(LibrarySnapshot(lastOperation: original))

        let result = await RetryResultFinalization.finalize(cancelled, store: store, replacing: original)
        let reloaded = try await ProjectLibraryStore(fileURL: file).load().lastOperation

        XCTAssertEqual(result?.stage, .cancelled)
        XCTAssertEqual(reloaded?.stage, .cancelled)
        XCTAssertEqual(reloaded?.operationID, operationID)
        XCTAssertEqual(reloaded?.projectID, projectID)
    }

    func testPreMarkerCancellationPreservesNewerTerminalResults() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let operationID = UUID()
        let projectID = UUID()
        let original = OperationResult(operationID: operationID, stage: .failed, message: "Original failure",
                                       completedAt: Date(timeIntervalSince1970: 1_000), failureLogPath: nil, projectID: projectID)
        let cancelled = OperationResult(operationID: operationID, stage: .cancelled, message: "Cancelled",
                                        completedAt: .now, failureLogPath: nil, projectID: projectID)
        let newer = [
            OperationResult(operationID: UUID(), stage: .completed, message: "Other operation", completedAt: .now, failureLogPath: nil, projectID: UUID()),
            OperationResult(operationID: operationID, stage: .failed, message: "New failure", completedAt: .now, failureLogPath: nil, projectID: projectID)
        ]
        for terminal in newer {
            try await store.save(LibrarySnapshot(lastOperation: terminal))
            _ = await RetryResultFinalization.finalize(cancelled, store: store, replacing: original)
            let reloaded = try await ProjectLibraryStore(fileURL: file).load().lastOperation
            XCTAssertEqual(reloaded?.operationID, terminal.operationID)
            XCTAssertEqual(reloaded?.stage, terminal.stage)
            XCTAssertEqual(reloaded?.message, terminal.message)
            XCTAssertEqual(reloaded?.projectID, terminal.projectID)
        }
    }

    func testRetryFinalizationReloadsMatchingTerminalResultAfterWriteFailure() async {
        let operationID = UUID()
        let pending = OperationResult(operationID: operationID, stage: .validating, message: "Retrying installation…", completedAt: .now, failureLogPath: nil)
        let cancelled = OperationResult(operationID: operationID, stage: .cancelled, message: "Cancelled", completedAt: .now, failureLogPath: nil)
        let newer = OperationResult(operationID: UUID(), stage: .completed, message: "Done", completedAt: .now, failureLogPath: nil)

        let matching = await RetryResultFinalization.finalize(cancelled, store: FailingUpdateStore(result: cancelled))
        let stillPending = await RetryResultFinalization.finalize(cancelled, store: FailingUpdateStore(result: pending))
        let newerResult = await RetryResultFinalization.finalize(cancelled, store: FailingUpdateStore(result: newer))
        XCTAssertEqual(matching?.stage, .cancelled)
        XCTAssertEqual(stillPending?.stage, .failed)
        XCTAssertTrue(stillPending?.message.contains("interrupted") == true)
        XCTAssertNil(newerResult)
        let unreadable = await RetryResultFinalization.finalize(cancelled, store: UnreadableStore())
        XCTAssertEqual(unreadable?.stage, .failed)
        XCTAssertTrue(unreadable?.message.contains("interrupted") == true)
        XCTAssertEqual(RetryResultFinalization.terminal(pending, operationID: operationID)?.stage, .failed)
    }

    private func makeProject(name: String) -> TrustedProject {
        TrustedProject(name: name, kind: .xcodeProject,
                       bookmark: ProjectBookmark(data: Data(), displayPath: "/\(name).xcodeproj", isStale: false),
                       buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
    }
}

private struct FailingUpdateStore: LibraryStore {
    let result: OperationResult

    func load() async throws -> LibrarySnapshot { LibrarySnapshot(lastOperation: result) }
    func save(_ snapshot: LibrarySnapshot) async throws { throw CocoaError(.fileWriteNoPermission) }
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        throw CocoaError(.fileWriteNoPermission)
    }
}

private struct UnreadableStore: LibraryStore {
    func load() async throws -> LibrarySnapshot { throw CocoaError(.fileReadNoPermission) }
    func save(_ snapshot: LibrarySnapshot) async throws { throw CocoaError(.fileWriteNoPermission) }
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        throw CocoaError(.fileWriteNoPermission)
    }
}
