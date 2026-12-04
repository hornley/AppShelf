import SwiftUI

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
    @State private var isRefreshingInventory = false
    @State private var alertState: AppShelfAlert?
    @State private var recovery: RecoverySheetState?
    @State private var showRecoveryReview = false
    @State private var selectedRecoveryBundleID: String?
    @State private var confirmationApp: InstalledApp?
    @State private var recoveryTask: Task<Void, Never>?
    @State private var recoveryPending = false
    @State private var inventoryRequestID = UUID()
    @State private var recoveryTaskID: UUID?
    @State private var presentedDeviceRefreshErrorAt: Date?

    init(container: AppContainer) {
        self.container = container
        _projectModel = ObservedObject(wrappedValue: container.projects)
    }

    private var deviceModel: DevicePickerViewModel { container.devices }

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
                              isRefreshing: isRefreshingInventory || recoveryPending,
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
        .alert(item: $alertState) { alert in
            Alert(title: Text(alert.title), message: Text("\(alert.message)\n\nNext step: \(alert.nextStep)"),
                  primaryButton: alert.logPath == nil ? .default(Text("OK")) : .default(Text("Show Details"), action: { revealLog(path: alert.logPath) }),
                  secondaryButton: .cancel(Text(alert.logPath == nil ? "Dismiss" : "Dismiss")))
        }
        .alert("Remove \(confirmationApp?.displayName ?? confirmationApp?.bundleID ?? "app")?", isPresented: Binding(get: { confirmationApp != nil }, set: { if !$0 { confirmationApp = nil; selectedRecoveryBundleID = nil } })) {
            Button("Remove App", role: .destructive) { confirmRemoval() }
            Button("Cancel", role: .cancel) { confirmationApp = nil; selectedRecoveryBundleID = nil }
        } message: {
            Text("Removing this app permanently deletes its local data. AppShelf will verify the same app is still present before removal.")
        }
        .sheet(item: $settingsProject) { project in ProjectSettingsView(model: projectModel, project: project) }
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
            Button("OK", role: .cancel) { container.projects.message = nil }
        } message: { Text("AppShelf could not complete this project or library change.\n\nNext step: Review the project location and settings, then try again.") }
        .task(id: deviceModel.selectedDeviceID) { await refreshInstalledApps() }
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
    private struct RecoverySheetState: Identifiable { let id = UUID(); let recovery: InstalledAppRecovery; var retryAvailable: Bool = false }
    private struct AppShelfAlert: Identifiable { let id = UUID(); let title: String; let message: String; let nextStep: String; let logPath: String? }

    private var activityView: some View {
        ActivityView(stage: currentStage, message: stageMessage, result: container.lastOperation,
                     error: nil, onRevealLog: { revealLog() }, onDismissError: {},
                     onReviewInstalledApps: { openRecoveryReview() },
                     onRetryInstallation: { retryInstallation() },
                     canReviewInstalledApps: recovery != nil && recovery?.retryAvailable == false && selectedRecoveryBundleID == nil && recovery?.recovery.deviceID == deviceModel.selectedDeviceID,
                     canRetryInstallation: recovery?.retryAvailable == true && recovery?.recovery.deviceID == deviceModel.selectedDeviceID,
                     recoveryBusy: recoveryPending,
                     recoveryBusyMessage: recoveryBusyMessage,
                     onCancelRecovery: { cancelRecoveryWork(reason: "Recovery cancelled; no app was removed.") })
    }

    private var recoveryBusyMessage: String {
        selectedRecoveryBundleID == nil ? "Retrying installation…" : "Removing and verifying the selected app…"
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
                detail: diagnostic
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
        guard runningProjectID == nil else { return }
        guard let device = deviceModel.selectedDevice else { alertState = AppShelfAlert(title: "Choose an iPhone", message: "No paired iPhone is selected.", nextStep: "Choose and refresh a paired iPhone before starting an operation.", logPath: nil); return }
        if action != .open && !project.trustedForBuildScripts { alertState = AppShelfAlert(title: "Project trust required", message: "This project has not been approved for build scripts.", nextStep: "Open Project Details and trust the project before building.", logPath: nil); return }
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
                    alertState = AppShelfAlert(title: "Operation failed", message: opError.userMessage, nextStep: recoveryStep, logPath: container.lastOperation?.failureLogPath)
                } else { alertState = AppShelfAlert(title: "Operation failed", message: "AppShelf could not complete the operation.", nextStep: "Review the activity details and try again.", logPath: container.lastOperation?.failureLogPath) }
                if let selectedDevice = deviceModel.selectedDevice, selectedDevice.id == device.id {
                    inventory = await container.installedAppsObservation(
                        on: selectedDevice,
                        refreshFailed: container.lastOperation?.inventoryRefreshFailure != nil
                    )
                }
                if let availableRecovery {
                    self.recovery = RecoverySheetState(recovery: availableRecovery)
                }
            }
        }
    }

    private func errorStateClear() { alertState = nil; currentStage = .idle; stageMessage = "" }
    private func cancel() {
        guard let activeOperationID else { return }
        if recoveryPending { recoveryTask?.cancel() }
        Task { await container.coordinator.cancel(operationID: activeOperationID) }
    }
    private func removeSelected() { guard runningProjectID == nil, !recoveryPending, let id = selectedProjectID, let project = container.projects.projects.first(where: { $0.id == id }) else { return }; container.projects.remove(project) }
    private func revealLog(path explicitPath: String? = nil) {
        guard let path = explicitPath ?? container.lastOperation?.failureLogPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func refreshInstalledApps(showAlert: Bool = true) async {
        guard let device = deviceModel.selectedDevice else { inventory = nil; return }
        inventoryRequestID = UUID()
        let requestID = inventoryRequestID
        isRefreshingInventory = true
        defer { isRefreshingInventory = false }
        do {
            let refreshed = try await container.refreshInstalledApps(on: device)
            guard deviceModel.selectedDeviceID == device.id, inventoryRequestID == requestID else { return }
            inventory = refreshed
        } catch {
            guard deviceModel.selectedDeviceID == device.id, inventoryRequestID == requestID else { return }
            inventory = await container.installedAppsObservation(on: device, refreshFailed: true)
            if showAlert {
                let message = "AppShelf could not read the selected iPhone’s installed apps."
                let logPath = await container.saveDiagnosticLog(
                    stage: .verifyingInstallation,
                    message: message,
                    detail: (error as? OperationError)?.diagnostic ?? error.localizedDescription
                )
                guard deviceModel.selectedDeviceID == device.id, inventoryRequestID == requestID else { return }
                alertState = AppShelfAlert(title: "Installed apps could not be refreshed", message: message, nextStep: "Reconnect and unlock the iPhone, then refresh again.", logPath: logPath)
            }
        }
    }

    private func openRecoveryReview() { guard recovery != nil else { return }; selectedRecoveryBundleID = nil; showRecoveryReview = true }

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
              currentDeviceID == recovery.recovery.deviceID else { return }
        let operationID = recovery.recovery.operationID
        let taskID = UUID()
        recoveryTaskID = taskID
        confirmationApp = nil
        recoveryPending = true
        recoveryTask?.cancel()
        recoveryTask = Task {
            defer {
                if recoveryTaskID == taskID {
                    recoveryPending = false
                    recoveryTask = nil
                    recoveryTaskID = nil
                }
            }
            guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
            do {
                let updated = try await container.coordinator.confirmRemoval(operationID: operationID, currentDeviceID: currentDeviceID, bundleID: selectedRecoveryBundleID, confirmed: true)
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                self.recovery = RecoverySheetState(recovery: updated, retryAvailable: true); self.selectedRecoveryBundleID = nil
                if let device = deviceModel.selectedDevice { inventory = await container.installedAppsObservation(on: device) }
            } catch {
                await container.refreshOperation()
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                if let recoveryDevice = operationDevice, recoveryDevice.id == currentDeviceID {
                    inventory = await container.installedAppsObservation(on: recoveryDevice, refreshFailed: true)
                }
                self.recovery = nil; self.selectedRecoveryBundleID = nil
                let removalFailed = (error as? OperationError)?.category == .removal
                let message = removalFailed
                    ? "AppShelf could not confirm whether the selected app was removed."
                    : "AppShelf could not verify the selected app’s removal."
                let logPath = await container.saveDiagnosticLog(
                    stage: .verifyingInstallation,
                    message: message,
                    detail: (error as? OperationError)?.diagnostic ?? error.localizedDescription
                )
                guard !Task.isCancelled, deviceModel.selectedDeviceID == currentDeviceID else { return }
                alertState = AppShelfAlert(title: removalFailed ? "App removal could not be confirmed" : "Removal could not be verified",
                    message: message,
                    nextStep: "Refresh installed apps to confirm whether the app is still present.",
                    logPath: logPath)
            }
        }
    }
    private func retryInstallation() {
        guard let recovery, recovery.retryAvailable, let request = operationRequest, let operationKind,
              let device = operationDevice, deviceModel.selectedDeviceID == recovery.recovery.deviceID else { return }
        let operationID = recovery.recovery.operationID
        let deviceID = recovery.recovery.deviceID
        let taskID = UUID()
        recoveryTaskID = taskID
        self.recovery = nil
        recoveryPending = true
        runningProjectID = request.project.id
        activeOperationID = operationID
        activeAction = operationKind == .renewAndInstall ? .renew : .build
        recoveryTask?.cancel()
        recoveryTask = Task {
            defer {
                if recoveryTaskID == taskID {
                    recoveryPending = false
                    recoveryTask = nil
                    recoveryTaskID = nil
                    runningProjectID = nil
                    activeOperationID = nil
                    activeAction = nil
                }
            }
            guard !Task.isCancelled, deviceModel.selectedDeviceID == deviceID else { return }
            do {
                let outcome = try await container.coordinator.retryInstallation(request, operationID: operationID, operationKind: operationKind, device: device) { stage, message in await MainActor.run { currentStage = stage; stageMessage = message } }
                guard !Task.isCancelled, deviceModel.selectedDeviceID == deviceID else { return }
                container.record(outcome.result); self.recovery = nil; operationRequest = nil; self.operationKind = nil; operationDevice = nil; await refreshInstalledApps()
            } catch is CancellationError {
                await container.refreshOperation()
                guard recoveryTaskID == taskID, deviceModel.selectedDeviceID == deviceID else { return }
                currentStage = .cancelled
                stageMessage = "Retry cancelled; no further cleanup was offered."
                operationRequest = nil; self.operationKind = nil; operationDevice = nil
            } catch {
                await container.refreshOperation()
                guard recoveryTaskID == taskID, !Task.isCancelled, deviceModel.selectedDeviceID == deviceID else { return }
                operationRequest = nil; self.operationKind = nil; operationDevice = nil
                alertState = AppShelfAlert(title: "Retry failed", message: (error as? OperationError)?.userMessage ?? "AppShelf could not retry installation.", nextStep: (error as? OperationError)?.nextStep ?? "Review the activity details and try again.", logPath: container.lastOperation?.failureLogPath)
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
