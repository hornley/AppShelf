import Foundation

struct InstalledAppRecovery: Sendable, Equatable {
    var operationID: UUID
    var deviceID: String
    var apps: [InstalledApp]
}

enum InstalledAppRecoveryError: Error, Equatable {
    case unavailable
    case deviceChanged
    case appMissingOrAmbiguous
    case notConfirmed
    case retryUnavailable
}

private struct RecoveryAttempt: Sendable {
    var deviceID: String
    var apps: [InstalledApp]
    var retryAvailable = false
    var retryUsed = false
    var removalAttempted = false
}

struct XcodeAppBuilder: AppBuilding {
    var commandRunner: any CommandRunning
    var xcodebuildURL: URL = URL(fileURLWithPath: "/usr/bin/xcodebuild")

    func build(_ request: BuildRequest) async throws -> BuildOutput {
        guard FileManager.default.fileExists(atPath: xcodebuildURL.path) else { throw OperationError.xcodeUnavailable }
        let container = request.projectURL.path
        let containerFlag = request.project.kind == .xcodeWorkspace ? "-workspace" : "-project"
        let settingsArgs = [containerFlag, container, "-scheme", request.project.buildSettings.scheme,
                            "-configuration", request.project.buildSettings.configuration,
                            "-derivedDataPath", request.derivedDataURL.path, "-destination", "id=\(request.destinationDeviceID)",
                            "-allowProvisioningUpdates", "-showBuildSettings", "-json"]
        let settings = try await commandRunner.run(CommandRequest(executableURL: xcodebuildURL, arguments: settingsArgs,
                                                                  workingDirectory: request.projectURL.deletingLastPathComponent()))
        guard settings.terminationStatus == 0 else { throw OperationError.buildFailed(settings.stderr.isEmpty ? settings.stdout : settings.stderr) }
        guard let rows = try? JSONSerialization.jsonObject(with: Data(settings.stdout.utf8)) as? [[String: Any]] else {
            throw OperationError.buildFailed("Xcode returned invalid build settings. Select a valid iPhone app scheme.")
        }
        let appRows = rows.filter { ($0["buildSettings"] as? [String: String])?["PRODUCT_TYPE"] == "com.apple.product-type.application" &&
                                    (($0["buildSettings"] as? [String: String])?["SUPPORTED_PLATFORMS"] ?? "").contains("iphoneos") }
        guard appRows.count == 1, let buildSettings = appRows[0]["buildSettings"] as? [String: String],
              let productName = buildSettings["FULL_PRODUCT_NAME"], productName.hasSuffix(".app"),
              let productDirectory = buildSettings["TARGET_BUILD_DIR"] else {
            throw OperationError.buildFailed("Xcode must report exactly one runnable iPhone app target for this scheme. Select an unambiguous app scheme.")
        }
        let args = [containerFlag, container, "-scheme", request.project.buildSettings.scheme,
                    "-configuration", request.project.buildSettings.configuration,
                    "-derivedDataPath", request.derivedDataURL.path, "-destination", "id=\(request.destinationDeviceID)",
                    "-allowProvisioningUpdates",
                    "build"]
        let output = try await commandRunner.run(CommandRequest(executableURL: xcodebuildURL, arguments: args,
                                                                workingDirectory: request.projectURL.deletingLastPathComponent()))
        guard output.terminationStatus == 0 else { throw OperationError.buildFailed(output.stderr.isEmpty ? output.stdout : output.stderr) }
        return BuildOutput(appURL: URL(fileURLWithPath: productDirectory).appendingPathComponent(productName),
                           stdout: output.stdout, stderr: output.stderr)
    }
}

actor BuildCoordinator: BuildInstalling {
    private let library: any LibraryStore
    private let deviceService: any DeviceService
    private let builder: any AppBuilding
    private let artifactInspector: any ArtifactInspector
    private let logStore: FailureLogStore
    private var activeOperation: UUID?
    private var activeBuild: Task<BuildOutput, Error>?
    private var cancelled = Set<UUID>()
    private var recoveries: [UUID: RecoveryAttempt] = [:]
    private var retryingRecovery = Set<UUID>()

    static func derivedDataDirectory(for project: TrustedProject,
                                     applicationSupportDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) -> URL {
        applicationSupportDirectory.appendingPathComponent("AppShelf/DerivedData/\(project.id.uuidString)", isDirectory: true)
    }

    init(library: any LibraryStore, deviceService: any DeviceService, builder: any AppBuilding,
         artifactInspector: any ArtifactInspector, logStore: FailureLogStore) {
        self.library = library; self.deviceService = deviceService; self.builder = builder
        self.artifactInspector = artifactInspector; self.logStore = logStore
    }

    func cancel(operationID: UUID) async {
        cancelled.insert(operationID)
        recoveries.removeValue(forKey: operationID)
        if activeOperation == operationID { activeBuild?.cancel() }
    }

    func open(project: TrustedProject, device: DeviceSelection,
              progress: @escaping @Sendable (OperationStage, String) async -> Void) async throws {
        guard activeOperation == nil else { throw OperationError.deviceUnavailable }
        let operationID = UUID()
        activeOperation = operationID
        defer { activeOperation = nil }
        await progress(.validating, "Checking the selected iPhone and last AppShelf installation…")
        try checkCancelled(operationID)
        guard project.lastInstallation?.deviceID == device.id,
              let bundleID = project.lastInstallation?.bundleID else { throw OperationError.identityMismatch }
        try await checkDevice(device.id)
        try checkCancelled(operationID)
        let apps = try await deviceService.listApps(deviceID: device.id)
        try checkCancelled(operationID)
        guard apps.contains(where: { $0.bundleID == bundleID }) else { throw OperationError.identityMismatch }
        await progress(.launching, "Opening \(bundleID)…")
        try checkCancelled(operationID)
        do { try await deviceService.launch(bundleID: bundleID, deviceID: device.id) }
        catch { throw OperationError.launchFailed(error.localizedDescription) }
        try checkCancelled(operationID)
        await progress(.completed, "Opened \(bundleID).")
    }

    func run(_ request: BuildRequest, device: DeviceSelection,
             progress: @escaping @Sendable (OperationStage, String) async -> Void) async throws -> OperationOutcome {
        try await run(request, operationKind: .buildAndInstall, device: device, progress: progress)
    }

    func run(_ request: BuildRequest, operationKind: OperationKind, device: DeviceSelection,
             progress: @escaping @Sendable (OperationStage, String) async -> Void) async throws -> OperationOutcome {
        guard activeOperation == nil else { throw OperationError.deviceUnavailable }
        activeOperation = request.operationID
        defer { activeOperation = nil; activeBuild = nil; cancelled.remove(request.operationID) }
        var stage: OperationStage = .validating
        do {
            guard request.destinationDeviceID == device.id else { throw OperationError.deviceUnavailable }
            let snapshot = try await library.load()
            guard let project = snapshot.projects.first(where: { $0.id == request.project.id }), project.trustedForBuildScripts else { throw OperationError.projectNotTrusted }
            guard request.project.kind == project.kind,
                  request.project.buildSettings.scheme == project.buildSettings.scheme,
                  request.project.buildSettings.configuration == project.buildSettings.configuration,
                  request.project.buildSettings.developmentTeam == project.buildSettings.developmentTeam,
                  request.derivedDataURL.standardizedFileURL == Self.derivedDataDirectory(for: project).standardizedFileURL else {
                throw OperationError.projectUnavailable
            }
            let resolved: ResolvedProjectBookmark
            do { resolved = try ProjectBookmarkAccess.resolve(project.bookmark) }
            catch { throw OperationError.projectUnavailable }
            guard resolved.url.standardizedFileURL == request.projectURL.standardizedFileURL,
                  FileManager.default.fileExists(atPath: resolved.url.path) else { throw OperationError.projectUnavailable }
            let hasSecurityScope = resolved.url.startAccessingSecurityScopedResource()
            defer { if hasSecurityScope { resolved.url.stopAccessingSecurityScopedResource() } }
            try checkCancelled(request.operationID)
            try await checkDevice(device.id)
            try checkCancelled(request.operationID)
            stage = .building; await progress(stage, "Building \(project.name)…")
            try checkCancelled(request.operationID)
            let trustedRequest = BuildRequest(operationID: request.operationID, project: project, projectURL: resolved.url,
                derivedDataURL: request.derivedDataURL, destinationDeviceID: device.id)
            let buildTask = Task { try await builder.build(trustedRequest) }
            activeBuild = buildTask
            let buildOutput = try await buildTask.value
            activeBuild = nil
            try checkCancelled(request.operationID)
            stage = .inspectingArtifact; await progress(stage, "Inspecting signed app…")
            let artifact: SignedArtifact
            do { artifact = try await artifactInspector.inspect(appURL: buildOutput.appURL) }
            catch { throw OperationError.signingFailed(error.localizedDescription) }
            try checkCancelled(request.operationID)
            try await checkDevice(device.id)
            try checkCancelled(request.operationID)
            stage = .installing; await progress(stage, "Installing in place…")
            try checkCancelled(request.operationID)
            do { try await deviceService.install(appURL: artifact.appURL, deviceID: device.id) }
            catch { throw OperationError.installFailed(error.localizedDescription) }
            try checkCancelled(request.operationID)
            stage = .verifyingInstallation; await progress(stage, "Verifying installed app…")
            let apps = try await deviceService.listApps(deviceID: device.id)
            try checkCancelled(request.operationID)
            guard apps.contains(where: { $0.bundleID == artifact.bundleID }) else { throw OperationError.identityMismatch }
            stage = .launching; await progress(stage, "Opening app…")
            try checkCancelled(request.operationID)
            do { try await deviceService.launch(bundleID: artifact.bundleID, deviceID: device.id) }
            catch { throw OperationError.launchFailed(error.localizedDescription) }
            try checkCancelled(request.operationID)
            let now = Date()
            let provenance = InstallationProvenance(deviceID: device.id, bundleID: artifact.bundleID,
                artifactSHA256: artifact.sha256, embeddedProfileExpiry: artifact.embeddedProfileExpiry,
                installedAt: now, lastObservedAt: now)
            let result = OperationResult(operationID: request.operationID, stage: .completed,
                message: successMessage(previous: project.lastInstallation?.embeddedProfileExpiry, current: artifact.embeddedProfileExpiry),
                completedAt: now, failureLogPath: nil)
            try await library.update { snapshot in
                guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { throw OperationError.projectUnavailable }
                snapshot.projects[index].lastInstallation = provenance
                snapshot.lastOperation = result
            }
            await progress(.completed, result.message)
            return OperationOutcome(operationID: request.operationID, result: result, provenance: provenance)
        } catch {
            let isCancelled = error is CancellationError || isCancelled(request.operationID)
            let finalStage: OperationStage = isCancelled ? .cancelled : .failed
            if isCancelled { recoveries.removeValue(forKey: request.operationID) }
            let message = isCancelled ? "Operation cancelled; no later stage was started." : FailureLogStore.redact(error.localizedDescription)
            let detail = (error as? OperationError)?.diagnostic
            let logOutput = detail.map { CommandOutput(stdout: "", stderr: $0, terminationStatus: 1) }
            let log: URL?
            do { log = try logStore.save(operationID: request.operationID, stage: stage, message: message, commandOutput: logOutput) }
            catch { log = nil }
            let result = OperationResult(operationID: request.operationID, stage: finalStage, message: message,
                                         completedAt: Date(), failureLogPath: log?.path)
            var resultPersisted = false
            do { try await library.update { $0.lastOperation = result }; resultPersisted = true }
            catch { }
            await progress(finalStage, message)
            if !isCancelled, log != nil, resultPersisted, !retryingRecovery.contains(request.operationID),
               let operationError = error as? OperationError,
               operationError.canStartInstalledAppRecovery(for: operationKind) {
                if let inventoryRefreshFailure = await prepareRecovery(operationID: request.operationID, deviceID: device.id) {
                    do {
                        try await library.update { snapshot in
                            guard snapshot.lastOperation?.operationID == request.operationID else { return }
                            snapshot.lastOperation?.inventoryRefreshFailure = inventoryRefreshFailure
                        }
                    } catch { }
                }
            }
            throw error
        }
    }

    func recovery(for operationID: UUID) -> InstalledAppRecovery? {
        guard let recovery = recoveries[operationID] else { return nil }
        return InstalledAppRecovery(operationID: operationID, deviceID: recovery.deviceID, apps: recovery.apps)
    }

    func retryIsAvailable(for operationID: UUID) -> Bool {
        recoveries[operationID]?.retryAvailable == true
    }

    /// Called only after the user selected one app and explicitly confirmed its removal.
    func confirmRemoval(operationID: UUID, currentDeviceID: String, bundleID: String,
                        confirmed: Bool) async throws -> InstalledAppRecovery {
        if isCancelled(operationID) {
            recoveries.removeValue(forKey: operationID)
            throw CancellationError()
        }
        guard confirmed else { throw InstalledAppRecoveryError.notConfirmed }
        guard var attempt = recoveries[operationID], !attempt.retryUsed, !attempt.removalAttempted,
              attempt.deviceID == currentDeviceID else {
            throw InstalledAppRecoveryError.unavailable
        }
        let initialMatches = attempt.apps.filter { $0.bundleID == bundleID }
        guard initialMatches.count == 1 else { throw InstalledAppRecoveryError.appMissingOrAmbiguous }
        attempt.removalAttempted = true
        recoveries[operationID] = attempt

        // Revalidate device identity and inventory after confirmation, directly before removal.
        let devices = try await deviceService.discoverPairedDevices()
        if isCancelled(operationID) { recoveries.removeValue(forKey: operationID); throw CancellationError() }
        guard let selected = devices.first(where: { $0.id == attempt.deviceID }),
              selected.id == currentDeviceID, selected.pairingState == "paired",
              selected.lastObservation?.connectionState == .connected,
              selected.lastObservation?.isLocked == false else {
            recoveries.removeValue(forKey: operationID)
            throw InstalledAppRecoveryError.deviceChanged
        }
        let beforeRemoval: [DeviceApp]
        do { beforeRemoval = try await deviceService.listApps(deviceID: attempt.deviceID) }
        catch { throw OperationError.inventoryFailed(error.localizedDescription) }
        if isCancelled(operationID) { recoveries.removeValue(forKey: operationID); throw CancellationError() }
        let matches = beforeRemoval.filter { $0.bundleID == bundleID }
        guard matches.count == 1 else { throw InstalledAppRecoveryError.appMissingOrAmbiguous }
        do { try await library.recordInstalledApps(deviceID: attempt.deviceID, apps: beforeRemoval) }
        catch { throw OperationError.persistenceFailed(error.localizedDescription) }
        if isCancelled(operationID) { recoveries.removeValue(forKey: operationID); throw CancellationError() }

        do { try await deviceService.removeApp(bundleID: bundleID, deviceID: attempt.deviceID) }
        catch {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw OperationError.removalFailed(error.localizedDescription)
        }
        if isCancelled(operationID) {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw CancellationError()
        }
        attempt.retryAvailable = false
        attempt.apps = beforeRemoval.map { InstalledApp(bundleID: $0.bundleID, displayName: $0.displayName,
                                                        version: $0.version, metadata: $0.metadata) }
        recoveries[operationID] = attempt

        let afterRemoval: [DeviceApp]
        do { afterRemoval = try await deviceService.listApps(deviceID: attempt.deviceID) }
        catch {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw OperationError.inventoryFailed(error.localizedDescription)
        }
        if isCancelled(operationID) {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw CancellationError()
        }
        do { try await library.recordInstalledApps(deviceID: attempt.deviceID, apps: afterRemoval) }
        catch {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw OperationError.persistenceFailed(error.localizedDescription)
        }
        if isCancelled(operationID) {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw CancellationError()
        }
        guard !afterRemoval.contains(where: { $0.bundleID == bundleID }) else {
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: attempt.deviceID)
            throw InstalledAppRecoveryError.appMissingOrAmbiguous
        }
        attempt.apps = afterRemoval.map { InstalledApp(bundleID: $0.bundleID, displayName: $0.displayName,
                                                        version: $0.version, metadata: $0.metadata) }
        attempt.retryAvailable = true
        recoveries[operationID] = attempt
        return InstalledAppRecovery(operationID: operationID, deviceID: attempt.deviceID, apps: attempt.apps)
    }

    /// A separate explicit UI action consumes the one retry granted by confirmed removal.
    func retryInstallation(_ request: BuildRequest, operationID: UUID, operationKind: OperationKind,
                           device: DeviceSelection,
                           progress: @escaping @Sendable (OperationStage, String) async -> Void) async throws -> OperationOutcome {
        guard let attempt = recoveries[operationID], attempt.retryAvailable, !attempt.retryUsed,
              request.operationID == operationID, device.id == attempt.deviceID else {
            throw InstalledAppRecoveryError.retryUnavailable
        }
        recoveries.removeValue(forKey: operationID)
        retryingRecovery.insert(operationID)
        defer { retryingRecovery.remove(operationID) }
        return try await run(request, operationKind: operationKind, device: device, progress: progress)
    }

    private func prepareRecovery(operationID: UUID, deviceID: String) async -> String? {
        do {
            try checkCancelled(operationID)
            let apps = try await deviceService.listApps(deviceID: deviceID)
            try checkCancelled(operationID)
            try await library.recordInstalledApps(deviceID: deviceID, apps: apps)
            try checkCancelled(operationID)
            recoveries[operationID] = RecoveryAttempt(deviceID: deviceID,
                apps: apps.map { InstalledApp(bundleID: $0.bundleID, displayName: $0.displayName,
                                               version: $0.version, metadata: $0.metadata) })
            return nil
        } catch {
            // A failed refresh preserves cached apps but invalidates their freshness.
            recoveries.removeValue(forKey: operationID)
            try? await library.markInstalledAppsStale(deviceID: deviceID)
            return "Installed app inventory could not be refreshed. The saved snapshot is stale; removal and retry are unavailable."
        }
    }

    private func checkCancelled(_ id: UUID) throws { if isCancelled(id) { throw CancellationError() } }
    private func isCancelled(_ id: UUID) -> Bool { cancelled.contains(id) || Task.isCancelled }

    private func checkDevice(_ id: String) async throws {
        let devices = try await deviceService.discoverPairedDevices()
        guard let current = devices.first(where: { $0.id == id }), current.pairingState == "paired",
              current.lastObservation?.connectionState == .connected else { throw OperationError.deviceUnavailable }
    }

    private func successMessage(previous: Date?, current: Date?) -> String {
        guard let current else { return "App installed and opened; signing expiry is unknown." }
        if let previous, previous == current { return "App installed and opened. Signing expiry is unchanged: \(current.formatted())." }
        if let previous { return "App installed and opened. Signing expiry changed from \(previous.formatted()) to \(current.formatted())." }
        return "App installed and opened. Signing expiry: \(current.formatted())."
    }
}
