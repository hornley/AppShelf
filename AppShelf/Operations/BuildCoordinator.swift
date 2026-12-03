import Foundation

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
            let message = isCancelled ? "Operation cancelled; no later stage was started." : FailureLogStore.redact(error.localizedDescription)
            let logOutput: CommandOutput?
            if case OperationError.buildFailed(let detail) = error {
                logOutput = CommandOutput(stdout: "", stderr: detail, terminationStatus: 1)
            } else { logOutput = nil }
            let log = try? logStore.save(operationID: request.operationID, stage: stage, message: message, commandOutput: logOutput)
            let result = OperationResult(operationID: request.operationID, stage: finalStage, message: message,
                                         completedAt: Date(), failureLogPath: log?.path)
            do { try await library.update { $0.lastOperation = result } }
            catch { await progress(finalStage, "\(message) Library update failed: \(error.localizedDescription)") }
            await progress(finalStage, message)
            throw error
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
