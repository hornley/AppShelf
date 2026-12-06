import SwiftUI

enum LibraryFailureLogContext {
    static func installedAppsRefresh(device: DeviceSelection, category: FailureErrorCategory,
                                     commandSummary: FailureCommandSummary?, sensitivePaths: [String] = []) -> FailureLogContext {
        FailureLogContext(operationKind: .installedAppsRefresh, category: category,
                          device: FailureDeviceContext(name: device.name, identifier: device.id),
                          commandSummary: commandSummary, sensitivePaths: sensitivePaths)
    }

    static func recovery(removalFailed: Bool, device: DeviceSelection?, category: FailureErrorCategory,
                         commandSummary: FailureCommandSummary?, sensitivePaths: [String] = []) -> FailureLogContext {
        FailureLogContext(operationKind: removalFailed ? .recoveryRemoval : .recoveryVerification,
                          category: category,
                          device: device.map { FailureDeviceContext(name: $0.name, identifier: $0.id) },
                          commandSummary: commandSummary, sensitivePaths: sensitivePaths)
    }

    static func recovery(removalFailed: Bool, device: DeviceSelection?, error: Error) -> FailureLogContext {
        let commandFailure = error as? DeviceServiceCommandFailure
        let operationError = error as? OperationError
        return recovery(removalFailed: removalFailed, device: device,
                        category: commandFailure?.category ?? operationError?.failureLogCategory ?? (removalFailed ? .removal : .inventory),
                        commandSummary: commandFailure?.summary ?? operationError?.failureCommandSummary,
                        sensitivePaths: commandFailure?.sensitivePaths ?? operationError?.failureSensitivePaths ?? [])
    }

    static func projectUpdate(projectPath: String?, commandSummary: FailureCommandSummary?) -> FailureLogContext {
        FailureLogContext(operationKind: .projectUpdateCheck, category: .projectInspection,
                          commandSummary: commandSummary,
                          sensitivePaths: projectPath.map { [$0, URL(fileURLWithPath: $0).deletingLastPathComponent().path] } ?? [])
    }
}

@MainActor
struct InstalledAppsRefreshFlow {
    private(set) var requestID = UUID()
    private(set) var isRefreshing = false

    mutating func begin() -> UUID {
        requestID = UUID()
        isRefreshing = true
        return requestID
    }

    func isCurrent(requestID: UUID, selectedDeviceID: String?, deviceID: String) -> Bool {
        selectedDeviceID == deviceID && self.requestID == requestID
    }

    mutating func finish(requestID: UUID) {
        if self.requestID == requestID { isRefreshing = false }
    }

    func handleFailure(_ error: Error, requestID: UUID, selectedDeviceID: String?, deviceID: String,
                       onFailure: () async -> Void) async {
        guard !(error is CancellationError),
              isCurrent(requestID: requestID, selectedDeviceID: selectedDeviceID, deviceID: deviceID) else { return }
        await onFailure()
    }
}

struct LibraryView: View {
    @ObservedObject var container: AppContainer
    @ObservedObject private var projectModel: ProjectLibraryViewModel
    @State private var selectedProjectID: UUID?
    @State private var settingsProject: TrustedProject?
    @State private var runningProjectID: UUID?
    @State private var currentStage: OperationStage = .idle
    @State private var stageMessage = ""
    @State private var activeOperationID: UUID?
    @State private var activeAction: Action?
    @State private var operationRequest: BuildRequest?
    @State private var operationKind: OperationKind?
    @State private var operationDevice: DeviceSelection?
    @State private var inventory: InstalledAppsObservation?
    @State private var inventoryRefreshFlow = InstalledAppsRefreshFlow()
    @State private var alertState: AppShelfAlert?
    @State private var pendingTrustAction: PendingTrustAction?
    @State private var recovery: RecoverySheetState?
    @State private var showRecoveryReview = false
    @State private var selectedRecoveryBundleID: String?
    @State private var confirmationApp: InstalledApp?
    @State private var recoveryTask: Task<Void, Never>?
    @State private var recoveryPending = false
    @State private var recoveryTaskID: UUID?
    @State private var presentedDeviceRefreshErrorAt: Date?
    @State private var projectFailureLogPath: String?

    init(container: AppContainer) {
        self.container = container
        _projectModel = ObservedObject(wrappedValue: container.projects)
    }

    private var deviceModel: DevicePickerViewModel { container.devices }

    private func saveProjectFailureLog() {
        guard let failure = projectModel.failure else { return }
        let failureID = failure.id
        projectFailureLogPath = nil
        Task {
            let path = await container.saveDiagnosticLog(
                stage: .validating, message: failure.message, detail: failure.diagnostic,
                commandOutput: failure.output,
                context: LibraryFailureLogContext.projectUpdate(
                    projectPath: failure.projectPath,
                    commandSummary: failure.output == nil ? nil : .xcodebuild))
            guard projectModel.failure?.id == failureID else { return }
            projectFailureLogPath = path
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AppShelf").font(.largeTitle.weight(.semibold))
                    Text("Your local Xcode project library").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                AddProjectView(model: projectModel).disabled(runningProjectID != nil || recoveryPending).keyboardShortcut("n", modifiers: [.command])
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            Divider()
            DevicePickerView(viewModel: deviceModel, onRefresh: {
                inventory = nil
            }, onRefreshComplete: {
                Task { await container.persistDeviceSelection(); await refreshInstalledApps() }
            })
            .disabled(runningProjectID != nil || recoveryPending)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .background(.bar)
            Divider()
            InstalledAppsView(device: deviceModel.selectedDevice, observation: inventory,
                              isRefreshing: inventoryRefreshFlow.isRefreshing || recoveryPending,
                              onRefresh: { Task { await refreshInstalledApps(showAlert: true) } })
                .padding(.horizontal, 20).padding(.vertical, 10)
            if projectModel.projects.isEmpty {
                VStack(spacing: 12) {
                    ContentUnavailableView(
                        "No projects yet",
                        systemImage: "folder.badge.plus",
                        description: Text("Add an Xcode project or workspace to keep its scheme and device installation details together.")
                    )
                    AddProjectView(model: projectModel)
                        .disabled(runningProjectID != nil || recoveryPending)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedProjectID) {
                    ForEach(projectModel.projects) { project in
                        projectRow(project)
                            .tag(project.id)
                    }
                    .onDeleteCommand { removeSelected() }
                }
                .listStyle(.inset)
            }
            activityView
        }
        .alert(alertState?.title ?? "", isPresented: Binding(get: { alertState != nil }, set: { if !$0 { alertState = nil } })) {
            if let alert = alertState {
                if alert.title == "Project trust required" {
                    Button("Allow") { allowPendingTrust() }
                } else if alert.logPath == nil {
                    Button("OK", role: .cancel) {}
                } else {
                    Button("Show Details") { revealLog(path: alert.logPath) }
                }
                if canReviewInstalledApps(from: alert) {
                    Button("Review Installed Apps") { openRecoveryReview(from: alert) }
                }
                Button("Dismiss", role: .cancel) { alertState = nil }
            }
        } message: {
            if let alert = alertState {
                Text("\(alert.message)\n\nNext step: \(alert.nextStep)")
            }
        }
        .alert("Remove \(confirmationApp?.displayName ?? confirmationApp?.bundleID ?? "app")?", isPresented: Binding(get: { confirmationApp != nil }, set: { if !$0 { confirmationApp = nil; selectedRecoveryBundleID = nil } })) {
            Button("Remove App", role: .destructive) { confirmRemoval() }
            Button("Cancel", role: .cancel) { confirmationApp = nil; selectedRecoveryBundleID = nil }
        } message: {
            Text("Removing this app permanently deletes its local data. AppShelf will verify the same app is still present before removal.")
        }
        .sheet(item: $settingsProject) { project in
            ProjectSettingsView(model: projectModel, project: project) { detail, output, projectPath in
                return await container.saveDiagnosticLog(
                    stage: .validating, message: "Project update check failed.", detail: detail, commandOutput: output,
                    context: LibraryFailureLogContext.projectUpdate(projectPath: projectPath,
                                                                    commandSummary: output == nil ? nil : .xcodebuild)
                )
            }
        }
        .sheet(isPresented: $showRecoveryReview) {
            if let recovery {
                RecoveryReviewView(recovery: recovery.recovery, selectedBundleID: $selectedRecoveryBundleID,
                                   onCancel: { showRecoveryReview = false; self.recovery = nil; selectedRecoveryBundleID = nil },
                                   onConfirm: { bundleID in
                                       selectedRecoveryBundleID = bundleID
                                       showRecoveryReview = false
                                       confirmationApp = recovery.recovery.apps.first { $0.bundleID == bundleID }
                                   })
            }
        }
        .alert("AppShelf", isPresented: Binding(get: { container.projects.message != nil }, set: { if !$0 { container.projects.message = nil } })) {
            if let path = projectFailureLogPath {
                Button("Show Details") { revealLog(path: path) }
            }
            Button("OK", role: .cancel) { container.projects.message = nil }
        } message: {
            Text("\(container.projects.message ?? "AppShelf could not complete this project or library change.")\n\nNext step: Review the project location and settings, then try again.")
        }
        .onChange(of: projectModel.failure?.id) { _, _ in saveProjectFailureLog() }
        .task(id: deviceModel.selectedDeviceID) { await refreshInstalledApps() }
        .task {
            await projectModel.checkAllProjectsForUpdates()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60 * 60)) }
                catch { return }
                guard !Task.isCancelled else { return }
                await projectModel.checkAllProjectsForUpdates()
            }
        }
        .onChange(of: deviceModel.selectedDeviceID) { _, _ in
            cancelRecoveryWork()
            showRecoveryReview = false
            recovery = nil
            selectedRecoveryBundleID = nil
            confirmationApp = nil
            inventory = nil
            operationRequest = nil
            operationKind = nil
            operationDevice = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            Task { await deviceModel.refresh(); await container.persistDeviceSelection(); await refreshInstalledApps() }
        }
        .onAppear { showDeviceRefreshFailureIfNeeded() }
        .onChange(of: deviceModel.refreshErrorAt) { _, _ in showDeviceRefreshFailureIfNeeded() }
    }

    private enum Action: Equatable { case open, build, renew }
    private struct PendingTrustAction { let projectID: UUID; let action: Action }
    private struct RecoverySheetState: Identifiable { let id = UUID(); let recovery: InstalledAppRecovery }
    private struct AppShelfAlert: Identifiable { let id = UUID(); let title: String; let message: String; let nextStep: String; let logPath: String?; var recoveryOperationID: UUID? = nil }

    static func canConfirmRemoval(recovery: InstalledAppRecovery, selectedDeviceID: String?, pendingRequest: BuildRequest?) -> Bool {
        guard selectedDeviceID == recovery.deviceID,
              let pendingRequest else { return false }
        return pendingRequest.operationID == recovery.operationID
    }

    private func canReviewInstalledApps(from alert: AppShelfAlert) -> Bool {
        guard let recoveryOperationID = alert.recoveryOperationID,
              let recovery,
              recovery.recovery.operationID == recoveryOperationID,
              selectedRecoveryBundleID == nil else { return false }
        return recovery.recovery.deviceID == deviceModel.selectedDeviceID
    }

    private var activityView: some View {
        ActivityView(stage: currentStage, message: stageMessage, result: container.lastOperation,
                     error: nil, onRevealLog: { revealLog() }, onDismissError: {},
                     onReviewInstalledApps: { openRecoveryReview() },
                     canReviewInstalledApps: recovery != nil && selectedRecoveryBundleID == nil && recovery?.recovery.deviceID == deviceModel.selectedDeviceID,
                     recoveryBusy: recoveryPending,
                     recoveryBusyMessage: recoveryBusyMessage,
                     onCancelRecovery: { cancelRecoveryWork(reason: "Recovery cancelled; no app was removed.") })
    }

    private var recoveryBusyMessage: String {
        "Removing, verifying, and resuming installation…"
    }

    private func showDeviceRefreshFailureIfNeeded() {
        guard let refreshErrorAt = deviceModel.refreshErrorAt,
              presentedDeviceRefreshErrorAt != refreshErrorAt else { return }
        presentedDeviceRefreshErrorAt = refreshErrorAt
        let diagnostic = deviceModel.refreshError
        Task {
            let logPath = await container.saveDiagnosticLog(
                stage: .validating,
                message: "AppShelf could not refresh the paired iPhone list.",
                detail: diagnostic,
                commandOutput: deviceModel.refreshFailureCommandOutput,
                context: FailureLogContext(operationKind: .deviceDiscovery, category: .deviceDiscovery,
                                           commandSummary: deviceModel.refreshFailureCommandSummary,
                                           sensitivePaths: deviceModel.refreshFailureSensitivePaths)
            )
            guard deviceModel.refreshErrorAt == refreshErrorAt else { return }
            alertState = AppShelfAlert(title: "iPhone discovery failed", message: "AppShelf could not refresh the paired iPhone list.", nextStep: "Reconnect the iPhone in Xcode, then refresh devices again.", logPath: logPath)
        }
    }

    @ViewBuilder
    private func projectRow(_ project: TrustedProject) -> some View {
        ProjectRowView(project: project, projectModel: projectModel, device: deviceModel.selectedDevice,
                       lastOperation: container.lastOperation, appObservation: inventory,
                       isRunning: runningProjectID == project.id, stage: currentStage, stageMessage: stageMessage,
                       canCancel: activeAction != .open, isBusy: runningProjectID != nil || recoveryPending,
                       onSettings: { settingsProject = project }, onLocate: { locate(project) },
                       onOpen: { operate(project, action: .open) }, onBuild: { operate(project, action: .build) },
                       onRenew: { operate(project, action: .renew) }, onCancel: { cancel() })
    }

    private func locate(_ project: TrustedProject) { guard let url = ProjectBookmarkAccess.chooseProject() else { return }; Task { _ = await container.projects.locate(project, at: url) } }

    private func operate(_ project: TrustedProject, action: Action) {
        guard runningProjectID == nil, !recoveryPending else { return }
        guard let device = deviceModel.selectedDevice else { alertState = AppShelfAlert(title: "Choose an iPhone", message: "No paired iPhone is selected.", nextStep: "Choose and refresh a paired iPhone before starting an operation.", logPath: nil); return }
        if action != .open && !project.trustedForBuildScripts {
            pendingTrustAction = PendingTrustAction(projectID: project.id, action: action)
            alertState = AppShelfAlert(title: "Project trust required", message: "This project has not been approved for build scripts.", nextStep: "Allow AppShelf to save approval before continuing.", logPath: nil)
            return
        }
        invalidateRecoveryState()
        operationRequest = nil
        operationKind = nil
        operationDevice = nil
        errorStateClear(); runningProjectID = project.id; activeAction = action
        let operationID = UUID(); activeOperationID = operationID
        Task {
            defer { runningProjectID = nil; activeOperationID = nil; activeAction = nil }
            do {
                if action == .open {
                    currentStage = .validating; stageMessage = "Checking the selected iPhone and last AppShelf installation…"
                    try await container.coordinator.open(project: project, device: device) { stage, message in await MainActor.run { currentStage = stage; stageMessage = message } }
                    container.record(OperationResult(operationID: operationID, stage: .completed, message: stageMessage, completedAt: .now, failureLogPath: nil))
                } else {
                    let resolved = try ProjectBookmarkAccess.resolve(project.bookmark)
                    let access = resolved.url.startAccessingSecurityScopedResource(); defer { if access { resolved.url.stopAccessingSecurityScopedResource() } }
                    let request = BuildRequest(operationID: operationID, project: project, projectURL: resolved.url,
                                               derivedDataURL: BuildCoordinator.derivedDataDirectory(for: project), destinationDeviceID: device.id)
                    let kind: OperationKind = action == .build ? .buildAndInstall : .renewAndInstall
                    operationRequest = request; operationKind = kind; operationDevice = device
                    let outcome = try await container.coordinator.run(request, operationKind: kind, device: device) { stage, message in await MainActor.run { currentStage = stage; stageMessage = message } }
                    container.record(outcome.result); operationRequest = nil; operationKind = nil; operationDevice = nil
                    await projectModel.load(); await container.refreshOperation(); await refreshInstalledApps()
                }
            } catch is CancellationError {
                currentStage = .cancelled; stageMessage = "Operation cancelled; no later stage was started."
            } catch {
                await container.refreshOperation(); currentStage = .failed
                stageMessage = (error as? OperationError)?.userMessage ?? "AppShelf could not complete the operation."
                let availableRecovery = await container.coordinator.recovery(for: operationID)
                if let opError = error as? OperationError {
                    let recoveryStep = container.lastOperation?.inventoryRefreshFailure ?? (opError.category == .freeAccountAppLimit && availableRecovery == nil
                        ? "Reconnect the iPhone and refresh its installed apps. AppShelf did not make any removal available."
                        : opError.nextStep
                    )
                    if let availableRecovery {
                        self.recovery = RecoverySheetState(recovery: availableRecovery)
                    }
                    alertState = AppShelfAlert(title: "Operation failed", message: opError.userMessage, nextStep: recoveryStep, logPath: container.lastOperation?.failureLogPath,
                                               recoveryOperationID: opError.category == .freeAccountAppLimit ? availableRecovery?.operationID : nil)
                } else { alertState = AppShelfAlert(title: "Operation failed", message: "AppShelf could not complete the operation.", nextStep: "Review the activity details and try again.", logPath: container.lastOperation?.failureLogPath) }
                if let selectedDevice = deviceModel.selectedDevice, selectedDevice.id == device.id {
                    inventory = await container.installedAppsObservation(
                        on: selectedDevice,
                        refreshFailed: container.lastOperation?.inventoryRefreshFailure != nil
                    )
                }
            }
        }
    }

    private func allowPendingTrust() {
        guard let pending = pendingTrustAction,
              var project = projectModel.project(id: pending.projectID) else { return }
        pendingTrustAction = nil
        project.trustedForBuildScripts = true
        Task {
            guard await projectModel.update(project),
                  let savedProject = projectModel.project(id: pending.projectID),
                  savedProject.trustedForBuildScripts else { return }
            operate(savedProject, action: pending.action)
        }
    }

    private func errorStateClear() { alertState = nil; currentStage = .idle; stageMessage = "" }

    private func invalidateRecoveryState() {
        recoveryTask?.cancel()
        recoveryTask = nil
        recoveryTaskID = nil
        recoveryPending = false
        recovery = nil
        showRecoveryReview = false
        selectedRecoveryBundleID = nil
        confirmationApp = nil
    }

    private func cancel() {
        guard let activeOperationID else { return }
        if recoveryPending { recoveryTask?.cancel() }
        Task { await container.coordinator.cancel(operationID: activeOperationID) }
    }
    private func removeSelected() { guard runningProjectID == nil, !recoveryPending, let id = selectedProjectID, let project = container.projects.projects.first(where: { $0.id == id }) else { return }; Task { await container.projects.remove(project) } }
    private func revealLog(path explicitPath: String? = nil) {
        guard let path = explicitPath ?? container.lastOperation?.failureLogPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func refreshInstalledApps(showAlert: Bool = true) async {
        guard let device = deviceModel.selectedDevice else { inventory = nil; return }
        let requestID = inventoryRefreshFlow.begin()
        defer { inventoryRefreshFlow.finish(requestID: requestID) }
        do {
            let refreshed = try await container.refreshInstalledApps(on: device)
            guard inventoryRefreshFlow.isCurrent(requestID: requestID, selectedDeviceID: deviceModel.selectedDeviceID,
                                                 deviceID: device.id) else { return }
            inventory = refreshed
        } catch {
            await inventoryRefreshFlow.handleFailure(error, requestID: requestID,
                selectedDeviceID: deviceModel.selectedDeviceID, deviceID: device.id) {
                let lastObservation = await container.installedAppsObservation(on: device, refreshFailed: true)
                guard inventoryRefreshFlow.isCurrent(requestID: requestID,
                    selectedDeviceID: deviceModel.selectedDeviceID, deviceID: device.id) else { return }
                inventory = lastObservation
                if showAlert {
                    let message = "AppShelf could not read the selected iPhone’s installed apps."
                    let logPath = await container.saveDiagnosticLog(
                        stage: .verifyingInstallation,
                        message: message,
                        detail: (error as? OperationError)?.diagnostic ?? error.localizedDescription,
                        commandOutput: (error as? DeviceServiceCommandFailure)?.output ?? (error as? OperationError)?.failureCommandOutput,
                        context: LibraryFailureLogContext.installedAppsRefresh(
                            device: device,
                            category: (error as? OperationError)?.failureLogCategory ?? .inventory,
                            commandSummary: (error as? DeviceServiceCommandFailure)?.summary ?? (error as? OperationError)?.failureCommandSummary,
                            sensitivePaths: (error as? DeviceServiceCommandFailure)?.sensitivePaths ?? (error as? OperationError)?.failureSensitivePaths ?? [])
                    )
                    guard inventoryRefreshFlow.isCurrent(requestID: requestID,
                        selectedDeviceID: deviceModel.selectedDeviceID, deviceID: device.id) else { return }
                    alertState = AppShelfAlert(title: "Installed apps could not be refreshed", message: message, nextStep: "Reconnect and unlock the iPhone, then refresh again.", logPath: logPath)
                }
            }
        }
    }

    private func openRecoveryReview() { guard recovery != nil else { return }; selectedRecoveryBundleID = nil; showRecoveryReview = true }

    private func openRecoveryReview(from alert: AppShelfAlert) {
        guard canReviewInstalledApps(from: alert),
              let operationID = alert.recoveryOperationID,
              recovery?.recovery.operationID == operationID,
              recovery?.recovery.deviceID == deviceModel.selectedDeviceID else { return }
        selectedRecoveryBundleID = nil
        showRecoveryReview = true
    }

    private func cancelRecoveryWork(reason: String = "Operation cancelled because the selected iPhone changed.") {
        let operationID = activeOperationID ?? recovery?.recovery.operationID
        let hadActiveWork = recoveryPending || activeOperationID != nil
        let cancelledDeviceID = deviceModel.selectedDeviceID
        let cancelledDevice = operationDevice ?? deviceModel.selectedDevice
        let pendingTask = recoveryTask
        recoveryTaskID = nil
        pendingTask?.cancel()
        recoveryTask = nil
        recoveryPending = false
        runningProjectID = nil
        activeOperationID = nil
        activeAction = nil
        operationRequest = nil
        operationKind = nil
        operationDevice = nil
        recovery = nil
        selectedRecoveryBundleID = nil
        confirmationApp = nil
        showRecoveryReview = false
        if hadActiveWork {
            currentStage = .cancelled
            stageMessage = reason
        }
        if hadActiveWork, let operationID {
            Task {
                await container.coordinator.cancel(operationID: operationID)
                await pendingTask?.value
                guard deviceModel.selectedDeviceID == cancelledDeviceID,
                      let device = cancelledDevice, device.id == cancelledDeviceID else { return }
                inventory = await container.installedAppsObservation(on: device)
            }
        }
    }

    private func confirmRemoval() {
        guard let recovery, let selectedRecoveryBundleID,
              let currentDeviceID = deviceModel.selectedDeviceID,
              Self.canConfirmRemoval(recovery: recovery.recovery, selectedDeviceID: currentDeviceID, pendingRequest: operationRequest) else {
            invalidateRecoveryState()
            return
        }
        let operationID = recovery.recovery.operationID
        let taskID = UUID()
        recoveryTaskID = taskID
        confirmationApp = nil
        recoveryPending = true
        recoveryTask?.cancel()
        recoveryTask = Task {
            var retryStarted = false
            defer {
                if recoveryTaskID == taskID {
                    if retryStarted {
                        runningProjectID = nil
                        activeOperationID = nil
                        activeAction = nil
                    }
                    recoveryPending = false
                    recoveryTask = nil
                    recoveryTaskID = nil
                }
            }
            guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
            do {
                _ = try await container.coordinator.confirmRemoval(operationID: operationID, currentDeviceID: currentDeviceID, bundleID: selectedRecoveryBundleID, confirmed: true)
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                guard let request = operationRequest, let operationKind, let device = operationDevice,
                      device.id == currentDeviceID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                if let selectedDevice = deviceModel.selectedDevice, selectedDevice.id == currentDeviceID {
                    inventory = await container.installedAppsObservation(on: selectedDevice)
                }
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                self.recovery = nil
                self.selectedRecoveryBundleID = nil
                runningProjectID = request.project.id
                activeOperationID = operationID
                activeAction = operationKind == .renewAndInstall ? .renew : .build
                retryStarted = true
                do {
                    let outcome = try await container.coordinator.retryInstallation(request, operationID: operationID,
                        operationKind: operationKind, device: device) { stage, message in
                            await MainActor.run { currentStage = stage; stageMessage = message }
                        }
                    guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    container.record(outcome.result)
                    operationRequest = nil; self.operationKind = nil; operationDevice = nil
                    await projectModel.load(); await container.refreshOperation(); await refreshInstalledApps()
                } catch is CancellationError {
                    await container.refreshOperation()
                    guard recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    currentStage = .cancelled
                    stageMessage = "Operation cancelled; no later stage was started."
                    operationRequest = nil; self.operationKind = nil; operationDevice = nil
                } catch {
                    await container.refreshOperation()
                    guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    currentStage = .failed
                    let opError = error as? OperationError
                    stageMessage = opError?.userMessage ?? "AppShelf could not complete the operation."
                    operationRequest = nil; self.operationKind = nil; operationDevice = nil
                    alertState = AppShelfAlert(title: "Operation failed", message: stageMessage,
                        nextStep: opError?.nextStep ?? "Review the activity details and try again.",
                        logPath: container.lastOperation?.failureLogPath)
                }
            } catch {
                await container.refreshOperation()
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                if let recoveryDevice = operationDevice, recoveryDevice.id == currentDeviceID {
                    inventory = await container.installedAppsObservation(on: recoveryDevice, refreshFailed: true)
                }
                self.recovery = nil; self.selectedRecoveryBundleID = nil
                let recoveryFailure = error as? InstalledAppRecoveryFailure
                let logError = recoveryFailure?.underlying ?? error
                let removalFailed = recoveryFailure?.stage == .removalCommand || (error as? OperationError)?.category == .removal
                let message: String
                let title: String
                switch recoveryFailure?.stage {
                case .some(.beforeRemoval):
                    title = "App removal was not started"
                    message = "AppShelf could not verify the device and app before removal. No removal command was run."
                case .some(.removalCommand):
                    title = "App removal could not be confirmed"
                    message = "AppShelf could not confirm whether the selected app was removed."
                case .some(.verification):
                    title = "Removal could not be verified"
                    message = "The removal command completed, but AppShelf could not verify the selected app’s removal."
                case nil:
                    message = removalFailed
                        ? "AppShelf could not confirm whether the selected app was removed."
                        : "AppShelf could not verify the selected app’s removal."
                    title = removalFailed ? "App removal could not be confirmed" : "Removal could not be verified"
                }
                let logPath = await container.saveDiagnosticLog(
                    stage: .verifyingInstallation,
                    message: message,
                    detail: (logError as? OperationError)?.diagnostic ?? (logError as? DeviceServiceCommandFailure)?.diagnostic ?? logError.localizedDescription,
                    commandOutput: (logError as? DeviceServiceCommandFailure)?.output ?? (logError as? OperationError)?.failureCommandOutput,
                    context: LibraryFailureLogContext.recovery(
                        removalFailed: removalFailed,
                        device: operationDevice.flatMap { $0.id == currentDeviceID ? $0 : nil },
                        error: logError)
                )
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                alertState = AppShelfAlert(title: title,
                    message: message,
                    nextStep: "Refresh installed apps to confirm whether the app is still present.",
                    logPath: logPath)
            }
        }
    }
}

private struct RecoveryReviewView: View {
    let recovery: InstalledAppRecovery
    @Binding var selectedBundleID: String?
    let onCancel: () -> Void
    let onConfirm: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review Installed Apps").font(.title2.weight(.semibold))
            Text("Select exactly one app to remove from the selected iPhone. No app is preselected.").foregroundStyle(.secondary)
            List(recovery.apps, id: \.bundleID, selection: $selectedBundleID) { app in
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.displayName?.isEmpty == false ? app.displayName! : app.bundleID)
                    Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                    if let version = app.version { Text("Version \(version)").font(.caption).foregroundStyle(.secondary) }
                }.tag(Optional(app.bundleID))
            }
            HStack { Spacer(); Button("Cancel", action: onCancel); Button("Continue", action: { if let selectedBundleID { onConfirm(selectedBundleID) } }).disabled(selectedBundleID == nil).keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(minWidth: 500, minHeight: 360)
    }
}
