import XCTest
@testable import AppShelf

final class ProjectUpdateCheckTests: XCTestCase {
    func testReopenedDetailsRedactsResolvedPathAfterLocate() async throws {
        let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.fixture"))
        defer { try? FileManager.default.removeItem(at: root) }
        let relocatedRoot = root.appendingPathComponent("Relocated Outside Home", isDirectory: true)
        let relocatedProject = relocatedRoot.appendingPathComponent("Private Fixture.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: relocatedProject, withIntermediateDirectories: true)
        try Data().write(to: relocatedProject.appendingPathComponent("project.pbxproj"))
        let relocated = await model.locate(project, at: relocatedProject)
        XCTAssertNotNil(relocated)
        let resolvedProjectPath = try ProjectBookmarkAccess.resolve(relocated!.bookmark).url.path
        let raw = "xcodebuild failed for \(resolvedProjectPath)"
        await inspector.setInspectionError(XcodeProjectInspectionError.commandFailed("Inspection failed", CommandOutput(stdout: raw, stderr: "", terminationStatus: 65)))

        let result = await model.checkForUpdates(relocated!)
        XCTAssertEqual(result.failureProjectPath, resolvedProjectPath)
        let reopenedRequest = await model.currentUpdateRequest(for: relocated!)
        XCTAssertEqual(reopenedRequest, result.request)
        let retainedOutput = await model.failureOutput(for: result.request)
        let retainedPath = await model.failureProjectPath(for: result.request)
        XCTAssertEqual(retainedOutput?.stdout, raw)
        XCTAssertEqual(retainedPath, resolvedProjectPath)
        let context = LibraryFailureLogContext.projectUpdate(projectPath: retainedPath, commandSummary: .xcodebuild)
        let directory = root.appendingPathComponent("logs", isDirectory: true)
        let logURL = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .validating,
            message: "Project update check failed.", commandOutput: retainedOutput, context: context)
        let log = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertFalse(log.contains(resolvedProjectPath))
        XCTAssertTrue(log.contains("[redacted path]"))
    }

    func testReopenedDetailsRedactsRelocatedPathWithoutProcessOutput() async throws {
        let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.fixture"))
        defer { try? FileManager.default.removeItem(at: root) }
        let relocatedRoot = root.appendingPathComponent("Relocated Outside Home", isDirectory: true)
        let relocatedProject = relocatedRoot.appendingPathComponent("Private Fixture.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: relocatedProject, withIntermediateDirectories: true)
        try Data().write(to: relocatedProject.appendingPathComponent("project.pbxproj"))
        let located = await model.locate(project, at: relocatedProject)
        let relocated = try XCTUnwrap(located)
        let resolvedProjectPath = try ProjectBookmarkAccess.resolve(relocated.bookmark).url.path
        let sourcePath = URL(fileURLWithPath: resolvedProjectPath).deletingLastPathComponent().appendingPathComponent("Sources/App.swift").path
        await inspector.setInspectionError(.commandFailed("Inspection failed near \(sourcePath)", nil))

        let result = await model.checkForUpdates(relocated)
        XCTAssertNil(result.failureOutput)
        XCTAssertEqual(result.failureProjectPath, resolvedProjectPath)
        let retainedOutput = await model.failureOutput(for: result.request)
        let retainedPath = await model.failureProjectPath(for: result.request)
        XCTAssertNil(retainedOutput)
        XCTAssertEqual(retainedPath, resolvedProjectPath)
        let context = LibraryFailureLogContext.projectUpdate(projectPath: retainedPath, commandSummary: nil)
        let directory = root.appendingPathComponent("logs", isDirectory: true)
        let logURL = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .validating,
            message: "Project update check failed.", diagnostic: "Inspection failed near \(sourcePath)", context: context)
        let log = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertFalse(log.contains(resolvedProjectPath))
        XCTAssertFalse(log.contains(sourcePath))
        XCTAssertTrue(log.contains("[redacted path]"))
    }

    func testProjectInspectionLogRedactsExternalProjectDirectoryAndSiblingSource() throws {
        let projectPath = "/Volumes/Work/PrivateApp/PrivateApp.xcodeproj"
        let sourcePath = "/Volumes/Work/PrivateApp/Sources/App.swift"
        let context = LibraryFailureLogContext.projectUpdate(projectPath: projectPath, commandSummary: .xcodebuild)
        let contents = try saveLog(context: context,
            output: CommandOutput(stdout: "error: failed to inspect \(sourcePath)", stderr: "", terminationStatus: 65))
        XCTAssertFalse(contents.contains(projectPath))
        XCTAssertFalse(contents.contains(sourcePath))
        XCTAssertTrue(contents.contains("[redacted path]"))
    }

    func testMalformedSchemeJSONPreservesProcessOutputThroughUpdateResultAndUIContext() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let projectURL = root.appendingPathComponent("Private Fixture.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        try Data().write(to: projectURL.appendingPathComponent("project.pbxproj"))
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
            bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
            buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil),
            lastInstallation: nil)
        let store = ProjectLibraryStore(fileURL: root.appendingPathComponent("library.json"))
        try await store.save(LibrarySnapshot(projects: [project]))
        let malformed = "{\"project\": \"\(projectURL.path)"
        let output = CommandOutput(stdout: malformed, stderr: "fixture parser output", terminationStatus: 0)
        let runner = MalformedJSONCommandRunner(output: output)
        let inspector = XcodeProjectInspector(commandRunner: runner)
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: inspector) }
        await model.load()

        let result = await model.checkForUpdates(project)
        XCTAssertEqual(result.failureOutput?.terminationStatus, 0)
        XCTAssertEqual(result.failureOutput?.stdout, malformed)
        let context = LibraryFailureLogContext.projectUpdate(projectPath: projectURL.path,
                                                               commandSummary: result.failureOutput == nil ? nil : .xcodebuild)
        let directory = root.appendingPathComponent("logs", isDirectory: true)
        let logURL = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .validating,
            message: "Project update check failed.", commandOutput: result.failureOutput, context: context)
        let log = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(log.contains("Operation kind: projectUpdateCheck"))
        XCTAssertTrue(log.contains("Error category: projectInspection"))
        XCTAssertTrue(log.contains("Command: xcodebuild"))
        XCTAssertTrue(log.contains("Exit status: 0"))
        XCTAssertFalse(log.contains(projectURL.path))
        XCTAssertFalse(log.contains("-project"))
    }

    func testRefreshUsesNewBundleIdentifierForSelectedDeviceStatusAndDoesNotPersistProjectChanges() async throws {
        let (model, store, project, root, _) = try await makeModel(inspection: inspection(bundleID: "org.example.updated"))
        defer { try? FileManager.default.removeItem(at: root) }
        await model.checkForUpdates(project)

        let identifier = await model.bundleIdentifier(for: project)
        XCTAssertEqual(identifier, "org.example.updated")
        let observation = InstalledAppsObservation(deviceID: "phone", apps: [InstalledApp(bundleID: "org.example.updated")],
                                                   observedAt: .now, freshness: .current, refreshFailed: false)
        XCTAssertEqual(observation.status(for: identifier, selectedDeviceID: "phone"), .installedObserved)

        let persisted = try await store.load().projects[0]
        XCTAssertEqual(persisted.buildSettings.scheme, project.buildSettings.scheme)
        XCTAssertEqual(persisted.buildSettings.configuration, project.buildSettings.configuration)
        XCTAssertEqual(persisted.lastInstallation?.artifactSHA256, project.lastInstallation?.artifactSHA256)
    }

    func testMissingSchemeEmptyIdentityAndAmbiguousInspectionBecomeUnknownWithoutStaleFallback() async throws {
        let scenarios: [Result<ProjectInspection, FixtureError>] = [
            .success(ProjectInspection(schemes: [SchemeInspection(scheme: "Other", configurations: ["Debug"], developmentTeam: nil, bundleIdentifier: "org.example.other")])),
            .success(ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Release"], developmentTeam: nil, bundleIdentifier: "org.example.other")])),
            .success(ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"], developmentTeam: nil, bundleIdentifier: "")])),
            .failure(.ambiguous)
        ]
        for scenario in scenarios {
            let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.stale"))
            defer { try? FileManager.default.removeItem(at: root) }
            await model.checkForUpdates(project)
            await inspector.setResult(scenario)
            await model.checkForUpdates(project)
            let identifier = await model.bundleIdentifier(for: project)
            XCTAssertNil(identifier)
            let state = await model.updateChecks[project.id]
            guard case .unknown(let nextStep, _) = state else { return XCTFail("Expected unknown identity") }
            XCTAssertTrue(nextStep.contains("scheme"))
        }
    }

    func testUnreadableBookmarkBecomesUnknown() async throws {
        let (_, _, original, root, _) = try await makeModel(inspection: inspection(bundleID: "org.example.updated"))
        defer { try? FileManager.default.removeItem(at: root) }
        var project = original
        project.bookmark.data = Data([0, 1, 2])
        let store = MemoryLibraryStore(snapshot: LibrarySnapshot(projects: [project]))
        let fixtureInspector = FixtureInspector(result: .success(ProjectInspection(schemes: [])))
        let unreadableModel = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: fixtureInspector) }
        await unreadableModel.load()
        await unreadableModel.checkForUpdates(project)
        let state = await unreadableModel.updateChecks[project.id]
        guard case .unknown(_, let detail) = state else { return XCTFail("Expected unknown identity") }
        XCTAssertNotNil(detail)
        let identifier = await unreadableModel.bundleIdentifier(for: project)
        XCTAssertNil(identifier)
    }

    func testOlderConcurrentCheckCannotReplaceNewerResult() async throws {
        let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.old"))
        defer { try? FileManager.default.removeItem(at: root) }
        await inspector.holdNextInspection()
        let older = Task { await model.checkForUpdates(project) }
        await inspector.waitForHeldInspection()
        await inspector.setResult(.success(inspection(bundleID: "org.example.newer")))
        await model.checkForUpdates(project)
        await inspector.releaseHeldInspection(with: inspection(bundleID: "org.example.older"))
        await older.value

        let identifier = await model.bundleIdentifier(for: project)
        XCTAssertEqual(identifier, "org.example.newer")
    }

    func testDeviceSelectionPreservesHeldProjectIdentityCheck() async throws {
        let (model, store, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.current"))
        defer { try? FileManager.default.removeItem(at: root) }
        await inspector.holdNextInspection()
        let pending = Task { await model.checkForUpdates(project) }
        await inspector.waitForHeldInspection()
        let device = DeviceSelection(id: "phone", name: "iPhone", platform: "iOS", pairingState: "paired")
        await model.setSelectedDevice(device)
        await inspector.releaseHeldInspection(with: inspection(bundleID: "org.example.current"))
        let result = await pending.value

        XCTAssertEqual(result.state, .updated(bundleIdentifier: "org.example.current"))
        let identifier = await model.bundleIdentifier(for: project)
        XCTAssertEqual(identifier, "org.example.current")
        let saved = try await store.load()
        XCTAssertEqual(saved.selectedDevice?.id, device.id)
    }

    func testSelectionCommitInvalidatesHeldUpdateResult() async throws {
        let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.old"))
        defer { try? FileManager.default.removeItem(at: root) }
        await inspector.holdNextInspection()
        let pending = Task { await model.checkForUpdates(project) }
        await inspector.waitForHeldInspection()
        _ = await model.select(scheme: "App", configuration: "Release", for: project)
        await inspector.releaseHeldInspection(with: inspection(bundleID: "org.example.stale"))
        await pending.value
        let state = await model.updateChecks[project.id]
        guard case .unknown? = state else { return XCTFail("Selection commit must invalidate the held identity") }
    }

    func testSelectionChangeInvalidatesRequestFingerprint() async throws {
        let (model, _, project, root, _) = try await makeModel(inspection: inspection(bundleID: "org.example.current"))
        defer { try? FileManager.default.removeItem(at: root) }
        let outcome = await model.checkForUpdates(project)
        let initiallyCurrent = await model.isCurrent(outcome.request)
        XCTAssertTrue(initiallyCurrent)
        _ = await model.select(scheme: "App", configuration: "Release", for: project)
        let remainsCurrent = await model.isCurrent(outcome.request)
        XCTAssertFalse(remainsCurrent)
    }

    func testCancellingBatchAfterHeldFirstInspectionDoesNotStartLaterProjects() async throws {
        let (model, store, first, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.first"))
        defer { try? FileManager.default.removeItem(at: root) }
        var second = first
        second.id = UUID()
        second.name = "Second"
        try await store.save(LibrarySnapshot(projects: [first, second]))
        await model.load()
        await inspector.holdNextInspection()
        let batch = Task { await model.checkAllProjectsForUpdates() }
        await inspector.waitForHeldInspection()
        batch.cancel()
        await inspector.releaseHeldInspection(with: inspection(bundleID: "org.example.first"))
        await batch.value
        let secondState = await model.updateChecks[second.id]
        XCTAssertNil(secondState)
    }

    func testCredentialBearingInspectionDiagnosticIsRedactedForLog() async throws {
        let log = FailureLogStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let raw = "xcodebuild failed\\nTOKEN=secret-value-847"
        let url = try log.save(operationID: UUID(), stage: .validating, message: "Project update check failed.",
                               commandOutput: CommandOutput(stdout: raw, stderr: "", terminationStatus: 1))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let contents = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(contents.contains("secret-value-847"))
        XCTAssertTrue(contents.contains("redacted credential-bearing diagnostic"))
    }

    func testProjectInspectionValidationFailureRetainsSuccessfulProcessStatus() async throws {
        let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.current"))
        defer { try? FileManager.default.removeItem(at: root) }
        await inspector.setInspectionError(.commandFailed("The scheme list was not valid JSON.", CommandOutput(stdout: "{}", stderr: "fixture stderr", terminationStatus: 0)))
        let result = await model.checkForUpdates(project)
        XCTAssertEqual(result.failureOutput?.terminationStatus, 0)
        XCTAssertEqual(result.failureOutput?.stderr, "fixture stderr")
    }

    func testShowDetailsCanReuseFailureOutputOnlyForItsCurrentRequest() async throws {
        let (model, _, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.current"))
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = CommandOutput(stdout: "fixture stdout", stderr: "fixture stderr", terminationStatus: 65)
        await inspector.setInspectionError(.commandFailed("The scheme list could not be read.", expected))

        let result = await model.checkForUpdates(project)
        let currentRequest = await model.currentUpdateRequest(for: project)
        XCTAssertEqual(currentRequest, result.request)
        let retained: CommandOutput?
        if let currentRequest { retained = await model.failureOutput(for: currentRequest) }
        else { retained = nil }
        XCTAssertEqual(retained?.terminationStatus, 65)
        XCTAssertEqual(retained?.stdout, "fixture stdout")
        XCTAssertEqual(retained?.stderr, "fixture stderr")

        _ = await model.select(scheme: "App", configuration: "Release", for: project)
        let staleOutput = await model.failureOutput(for: result.request)
        let newRequest = await model.currentUpdateRequest(for: project)
        let outputForNewRequest: CommandOutput?
        if let newRequest { outputForNewRequest = await model.failureOutput(for: newRequest) }
        else { outputForNewRequest = nil }
        XCTAssertNil(staleOutput)
        XCTAssertNil(outputForNewRequest)
    }

    func testDiagnosticLogReferenceOnlyRevealsForItsExactCurrentRequest() async throws {
        let (model, _, project, root, _) = try await makeModel(inspection: inspection(bundleID: "org.example.current"))
        defer { try? FileManager.default.removeItem(at: root) }

        let outcome = await model.checkForUpdates(project)
        let reference = ProjectUpdateDiagnosticLogReference(path: "/tmp/current-diagnostic.log", request: outcome.request)
        XCTAssertEqual(reference.visiblePath(for: outcome.request), "/tmp/current-diagnostic.log")

        let laterOutcome = await model.checkForUpdates(project)
        XCTAssertNotEqual(laterOutcome.request.generation, outcome.request.generation)
        XCTAssertNil(reference.visiblePath(for: laterOutcome.request))
        let laterReference = ProjectUpdateDiagnosticLogReference(path: "/tmp/later-diagnostic.log", request: laterOutcome.request)
        XCTAssertEqual(laterReference.visiblePath(for: laterOutcome.request), "/tmp/later-diagnostic.log")

        _ = await model.select(scheme: "App", configuration: "Release", for: project)
        let changedRequest = await model.currentUpdateRequest(for: project)
        XCTAssertNil(laterReference.visiblePath(for: changedRequest))
        XCTAssertNil(laterReference.visiblePath(for: nil))
    }

    func testRemovingProjectClearsRetainedUpdateFailureAndInvalidatesRequest() async throws {
        let (model, store, project, root, inspector) = try await makeModel(inspection: inspection(bundleID: "org.example.current"))
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = CommandOutput(stdout: "fixture stdout", stderr: "fixture stderr", terminationStatus: 65)
        await inspector.setInspectionError(.commandFailed("The scheme list could not be read.", expected))

        let result = await model.checkForUpdates(project)
        XCTAssertEqual(result.failureOutput?.terminationStatus, 65)
        let currentRequest = await model.currentUpdateRequest(for: project)
        XCTAssertEqual(currentRequest, result.request)
        let retainedOutput: CommandOutput?
        if let currentRequest { retainedOutput = await model.failureOutput(for: currentRequest) }
        else { retainedOutput = nil }
        XCTAssertEqual(retainedOutput?.stdout, "fixture stdout")

        await model.remove(project)

        let remainingProjects = try await store.load().projects
        XCTAssertTrue(remainingProjects.isEmpty)
        let removedRequest = await model.currentUpdateRequest(for: project)
        let removedOutput = await model.failureOutput(for: result.request)
        let remainsCurrent = await model.isCurrent(result.request)
        let removedState = await model.updateChecks[project.id]
        XCTAssertNil(removedRequest)
        XCTAssertNil(removedOutput)
        XCTAssertFalse(remainsCurrent)
        XCTAssertNil(removedState)
    }

    func testManualInventoryRefreshContextLogsFixedCommandDeviceAndStatus() throws {
        let device = DeviceSelection(id: "fixture-device-id", name: "Fixture iPhone", platform: "iOS", pairingState: "paired", lastObservation: nil)
        let output = CommandOutput(stdout: "query --device fixture-device-id /private/project/apps.json", stderr: "fixture query failed", terminationStatus: 0)
        let context = LibraryFailureLogContext.installedAppsRefresh(device: device, category: .inventory, commandSummary: .devicectlDeviceInfoApps)
        let contents = try saveLog(context: context, output: output)
        XCTAssertTrue(contents.contains("Operation kind: installedAppsRefresh"))
        XCTAssertTrue(contents.contains("Error category: inventory"))
        XCTAssertTrue(contents.contains("Device name: Fixture iPhone"))
        XCTAssertTrue(contents.contains("Device identifier: fixture-device-id"))
        XCTAssertTrue(contents.contains("Command: xcrun devicectl device info apps"))
        XCTAssertTrue(contents.contains("Exit status: 0"))
        XCTAssertFalse(contents.contains("--device"))
        XCTAssertFalse(contents.contains("/private/project"))
    }

    func testRecoveryRemovalAndVerificationUseDistinctLogContextsAndCommands() throws {
        let device = DeviceSelection(id: "fixture-device-id", name: "Fixture iPhone", platform: "iOS", pairingState: "paired", lastObservation: nil)
        let removalOutput = CommandOutput(stdout: "uninstall --bundle-id org.example.fixture", stderr: "fixture removal failed", terminationStatus: 9)
        let removal = try saveLog(context: LibraryFailureLogContext.recovery(removalFailed: true, device: device, category: .removal, commandSummary: .devicectlDeviceUninstallApp), output: removalOutput)
        XCTAssertTrue(removal.contains("Operation kind: recoveryRemoval"))
        XCTAssertTrue(removal.contains("Error category: removal"))
        XCTAssertTrue(removal.contains("Command: xcrun devicectl device uninstall app"))
        XCTAssertTrue(removal.contains("Exit status: 9"))
        XCTAssertFalse(removal.contains("--bundle-id"))
        XCTAssertFalse(removal.contains("org.example.fixture"))

        let verifyOutput = CommandOutput(stdout: "query --output /private/fixture/apps.json", stderr: "verification failed", terminationStatus: 0)
        let verification = try saveLog(context: LibraryFailureLogContext.recovery(removalFailed: false, device: device, category: .inventory, commandSummary: .devicectlDeviceInfoApps), output: verifyOutput)
        XCTAssertTrue(verification.contains("Operation kind: recoveryVerification"))
        XCTAssertTrue(verification.contains("Error category: inventory"))
        XCTAssertTrue(verification.contains("Command: xcrun devicectl device info apps"))
        XCTAssertTrue(verification.contains("Exit status: 0"))
        XCTAssertFalse(verification.contains("--output"))
    }

    func testProjectUpdateLoggingContextRedactsProjectPathAndKeepsInspectionCategory() throws {
        let projectPath = "/private/fixture/Secret Project.xcodeproj"
        let output = CommandOutput(stdout: "xcodebuild -project \(projectPath) -scheme Private", stderr: "inspection failed", terminationStatus: 65)
        let context = LibraryFailureLogContext.projectUpdate(projectPath: projectPath, commandSummary: .xcodebuild)
        let contents = try saveLog(context: context, output: output)
        XCTAssertTrue(contents.contains("Operation kind: projectUpdateCheck"))
        XCTAssertTrue(contents.contains("Error category: projectInspection"))
        XCTAssertTrue(contents.contains("Command: xcodebuild"))
        XCTAssertTrue(contents.contains("Exit status: 65"))
        XCTAssertFalse(contents.contains(projectPath))
        XCTAssertFalse(contents.contains("-project"))
        XCTAssertFalse(contents.contains("Private"))
    }

    private func saveLog(context: FailureLogContext, output: CommandOutput) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .verifyingInstallation,
            message: "Fixture operation failed", commandOutput: output, context: context)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func makeModel(inspection: ProjectInspection) async throws -> (ProjectLibraryViewModel, ProjectLibraryStore, TrustedProject, URL, FixtureInspector) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let projectURL = root.appendingPathComponent("Fixture.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        try Data().write(to: projectURL.appendingPathComponent("project.pbxproj"))
        let provenance = InstallationProvenance(deviceID: "phone", bundleID: "org.example.old", artifactSHA256: "fixture",
                                                embeddedProfileExpiry: nil, installedAt: .now, lastObservedAt: .now)
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil),
                                     lastInstallation: provenance)
        let store = ProjectLibraryStore(fileURL: root.appendingPathComponent("library.json"))
        try await store.save(LibrarySnapshot(projects: [project]))
        let inspector = FixtureInspector(result: .success(inspection))
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: inspector) }
        await model.load()
        return (model, store, project, root, inspector)
    }

    private func inspection(bundleID: String) -> ProjectInspection {
        ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"], developmentTeam: nil,
                                                     bundleIdentifier: bundleID)])
    }
}

private actor MalformedJSONCommandRunner: CommandRunning {
    let output: CommandOutput
    init(output: CommandOutput) { self.output = output }
    func run(_ request: CommandRequest) async throws -> CommandOutput { output }
}

private actor FixtureInspector: ProjectInspector {
    private var result: Result<ProjectInspection, FixtureError>
    private var inspectionError: XcodeProjectInspectionError?
    private var holdNext = false
    private var heldInspection: CheckedContinuation<ProjectInspection, Never>?
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private var heldStarted = false
    init(result: Result<ProjectInspection, FixtureError>) { self.result = result }
    func setResult(_ result: Result<ProjectInspection, FixtureError>) { self.result = result }
    func setInspectionError(_ error: XcodeProjectInspectionError) { inspectionError = error }
    func holdNextInspection() { holdNext = true; heldStarted = false }
    func waitForHeldInspection() async {
        if heldStarted { return }
        await withCheckedContinuation { startedWaiter = $0 }
    }
    func releaseHeldInspection(with inspection: ProjectInspection) {
        heldInspection?.resume(returning: inspection)
        heldInspection = nil
    }
    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        if let inspectionError { throw inspectionError }
        if holdNext {
            holdNext = false
            heldStarted = true
            startedWaiter?.resume()
            startedWaiter = nil
            return await withCheckedContinuation { heldInspection = $0 }
        }
        return try result.get()
    }
}

private enum FixtureError: LocalizedError {
    case ambiguous
    var errorDescription: String? { "The fixture contains multiple eligible app targets." }
}

private actor MemoryLibraryStore: LibraryStore {
    private var snapshot: LibrarySnapshot
    init(snapshot: LibrarySnapshot) { self.snapshot = snapshot }
    func load() async throws -> LibrarySnapshot { snapshot }
    func save(_ snapshot: LibrarySnapshot) async throws { self.snapshot = snapshot }
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        try mutation(&snapshot)
        return snapshot
    }
    func recordInstalledApps(deviceID: String, apps: [DeviceApp], observedAt: Date) async throws -> LibrarySnapshot { snapshot }
    func markInstalledAppsStale(deviceID: String) async throws -> LibrarySnapshot { snapshot }
}
