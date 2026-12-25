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

enum RetryResultFinalization {
    static func isPending(_ result: OperationResult?, operationID: UUID) -> Bool {
        result?.operationID == operationID && result?.stage == .validating && result?.message == "Retrying installation…"
    }

    static func interrupted(_ result: OperationResult) -> OperationResult {
        OperationResult(operationID: result.operationID, stage: .failed,
                        message: "The installation retry was interrupted. Refresh installed apps before trying again.",
                        completedAt: result.completedAt, failureLogPath: nil, projectID: result.projectID)
    }

    static func terminal(_ current: OperationResult?, operationID: UUID) -> OperationResult? {
        guard let current, current.operationID == operationID else { return nil }
        if isPending(current, operationID: operationID) { return interrupted(current) }
        return current.stage == .validating ? nil : current
    }

    static func replacingPending(_ current: OperationResult?, with result: OperationResult) -> OperationResult? {
        guard isPending(current, operationID: result.operationID) else { return current }
        return result
    }

    static func matchesOriginalFailure(_ current: OperationResult?, original: OperationResult?, operationID: UUID) -> Bool {
        guard let current, let original, original.operationID == operationID, original.stage == .failed else { return false }
        return current.operationID == original.operationID && current.stage == original.stage &&
            current.completedAt.timeIntervalSince1970.rounded(.down) == original.completedAt.timeIntervalSince1970.rounded(.down) &&
            current.message == original.message && current.failureLogPath == original.failureLogPath &&
            current.projectID == original.projectID && current.inventoryRefreshFailure == original.inventoryRefreshFailure
    }

    static func finalize(_ result: OperationResult, store: any LibraryStore, replacing original: OperationResult? = nil) async -> OperationResult? {
        let snapshot: LibrarySnapshot?
        do {
            snapshot = try await store.update { snapshot in
                if snapshot.lastOperation == nil || matchesOriginalFailure(snapshot.lastOperation, original: original, operationID: result.operationID) {
                    snapshot.lastOperation = result
                } else {
                    snapshot.lastOperation = replacingPending(snapshot.lastOperation, with: result)
                }
            }
        } catch {
            snapshot = try? await store.load()
        }
        return terminal(snapshot?.lastOperation, operationID: result.operationID) ?? (snapshot == nil ? interrupted(result) : nil)
    }
}

enum OpenResultFinalization {
    static func matches(_ current: OperationResult?, original: OperationResult?) -> Bool {
        guard let current else { return original == nil }
        guard let original else { return false }
        return current.operationID == original.operationID && current.stage == original.stage &&
            current.message == original.message && current.completedAt == original.completedAt &&
            current.failureLogPath == original.failureLogPath && current.projectID == original.projectID &&
            current.inventoryRefreshFailure == original.inventoryRefreshFailure
    }

    static func finalize(_ result: OperationResult, store: any LibraryStore, replacing original: OperationResult?) async throws -> OperationResult? {
        let snapshot = try await store.update { snapshot in
            let current = snapshot.lastOperation
            if matches(current, original: original) || current?.operationID == result.operationID { snapshot.lastOperation = result }
        }
        return snapshot.lastOperation?.operationID == result.operationID ? snapshot.lastOperation : nil
    }
}

struct LibrarySelectionState: Equatable {
    private(set) var selectedProjectID: UUID?
    private(set) var selectedAppBundleID: String?
    private(set) var inspectedIdentities: [UUID: String] = [:]

    mutating func selectProject(_ id: UUID) {
        selectedProjectID = id
        selectedAppBundleID = nil
    }

    mutating func selectApp(_ bundleID: String, projects: [TrustedProject]) {
        selectedAppBundleID = bundleID
        selectedProjectID = matchingProjectID(for: bundleID, projects: projects)
    }

    mutating func receiveInspectedIdentities(_ identities: [UUID: String], projects: [TrustedProject]) {
        inspectedIdentities = identities
        guard let selectedAppBundleID else { return }
        selectedProjectID = matchingProjectID(for: selectedAppBundleID, projects: projects)
    }

    func matchingProjectID(for bundleID: String, projects: [TrustedProject]) -> UUID? {
        projects.first { inspectedIdentities[$0.id] == bundleID }?.id
    }
}

struct LibraryView: View {
    @ObservedObject var container: AppContainer
    @ObservedObject private var projectModel: ProjectLibraryViewModel
    @State private var selection = LibrarySelectionState()
    @State private var settingsProject: TrustedProject?
    @State private var runningProjectID: UUID?
    @State private var currentStage: OperationStage = .idle
    @State private var stageMessage = ""
    @State private var activeOperationID: UUID?
    @State private var activityOperationID: UUID?
    @State private var cancelledOpenOperations: Set<UUID> = []
    @State private var openTask: Task<Void, Never>?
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
    @State private var recoveryCancellationPending = false
    @State private var recoveryTaskID: UUID?
    @State private var presentedDeviceRefreshErrorAt: Date?
    @State private var projectFailureLogPath: String?
    @State private var addProjectFailureDiagnostic = ProjectAddFailureDiagnostic()

    init(container: AppContainer) {
        self.container = container
        _projectModel = ObservedObject(wrappedValue: container.projects)
    }

    private var deviceModel: DevicePickerViewModel { container.devices }
    private var showsQAInstalledApps: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment["APPSHELF_QA_INSTALLED_APPS"] == "1"
#else
        false
#endif
    }
    private var selectedProject: TrustedProject? { projectModel.projects.first { $0.id == selection.selectedProjectID } }
    private var selectedInstalledApp: InstalledApp? {
        guard let bundleID = selection.selectedAppBundleID,
              selection.matchingProjectID(for: bundleID, projects: projectModel.projects) == nil else { return nil }
        let availableApps: [InstalledApp]
#if DEBUG
        availableApps = showsQAInstalledApps ? InstalledAppsView.qaSampleApps : inventory?.apps ?? []
#else
        availableApps = inventory?.apps ?? []
#endif
        return availableApps.first { $0.bundleID == bundleID }
    }

    private func selectInstalledApp(_ app: InstalledApp) {
        selection.selectApp(app.bundleID, projects: projectModel.projects)
    }

    private func projectAttention(_ project: TrustedProject) -> Bool {
        container.lastOperation?.projectID == project.id && container.lastOperation?.stage == .failed
    }

    private func projectInventoryStatus(_ project: TrustedProject, now: Date) -> ProjectInventoryStatus {
        inventory?.status(for: selection.inspectedIdentities[project.id], selectedDeviceID: deviceModel.selectedDeviceID, now: now) ?? .unknown
    }

    private func projectInventoryColor(_ project: TrustedProject, now: Date) -> Color {
        if projectAttention(project) { return .orange }
        switch projectInventoryStatus(project, now: now) {
        case .installedObserved: return .green
        case .absentObserved: return .secondary
        case .lastObservedInstalled, .lastObservedAbsent: return .orange
        case .unknown: return .gray
        }
    }

    private func projectInventoryLabel(_ project: TrustedProject, now: Date) -> String {
        if projectAttention(project) { return "Needs attention" }
        switch projectInventoryStatus(project, now: now) {
        case .installedObserved: return "Installed, observed"
        case .absentObserved: return "Not installed, observed"
        case .lastObservedInstalled: return "Last observed installed; inventory is stale"
        case .lastObservedAbsent: return "Last observed absent; inventory is stale"
        case .unknown: return "Inventory status unknown"
        }
    }

    private var noSelectionDetail: some View {
        VStack(alignment: .leading, spacing: 16) {
            ContentUnavailableView("Select a project or installed app", systemImage: "sidebar.left",
                                   description: Text("Choose an item in the sidebar to see its status and available actions."))
            if let failed = container.lastOperation, failed.stage == .failed,
               let project = projectModel.projects.first(where: { $0.id == failed.projectID }) {
                GroupBox("Needs attention · \(project.name)") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(failed.message).foregroundStyle(.secondary)
                        Button("Show Details") { revealLog(path: failed.failureLogPath) }
                            .disabled(failed.failureLogPath == nil)
                        Button("Open Project") { selection.selectProject(project.id) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 36)
            }
            Spacer()
        }
        .padding(.top, 40)
    }

    private func unmanagedAppDetail(_ app: InstalledApp, now: Date) -> some View {
        let currentInventory = inventory?.refreshed(at: now)
        return VStack(alignment: .leading, spacing: 16) {
            Text(app.displayName?.isEmpty == false ? app.displayName! : app.bundleID).font(.largeTitle.weight(.semibold))
            Text(app.bundleID).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            Label("Installed app · \(currentInventory?.label ?? "Unknown inventory")", systemImage: "iphone.gen3")
                .foregroundStyle(currentInventory?.isCurrent == true ? Color.secondary : Color.orange)
            Text("AppShelf can open this app while it is present on the selected iPhone. Rebuilding or renewing it requires adding its Xcode project to the library.")
                .foregroundStyle(.secondary)
            Button("Open", systemImage: "arrow.up.forward.app") { openInstalledApp(app) }
                .buttonStyle(.borderedProminent)
                .disabled(runningProjectID != nil || recoveryPending || deviceModel.selectedDevice == nil || currentInventory?.isCurrent != true)
            if activeAction == .open, activeOperationID != nil {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openInstalledApp(_ app: InstalledApp) {
        guard let device = deviceModel.selectedDevice, runningProjectID == nil, !recoveryPending else { return }
        invalidateRecoveryState()
        operationRequest = nil
        operationKind = nil
        operationDevice = nil
        errorStateClear(); runningProjectID = UUID(); activeAction = .open
        let operationID = UUID(); activeOperationID = operationID; activityOperationID = operationID
        currentStage = .validating; stageMessage = "Checking that \(app.bundleID) is still installed…"
        openTask = Task {
            defer { cancelledOpenOperations.remove(operationID); if activeOperationID == operationID { runningProjectID = nil; activeOperationID = nil; activeAction = nil; openTask = nil } }
            var originalResult: OperationResult?
            do {
                originalResult = try await container.store.load().lastOperation
                guard activeOperationID == operationID else { return }
                if cancelledOpenOperations.contains(operationID) { throw CancellationError() }
                try await container.coordinator.openInstalledApp(bundleID: app.bundleID, operationID: operationID, device: device) { stage, message in
                    await MainActor.run { if activeOperationID == operationID { currentStage = stage; stageMessage = message } }
                }
                guard activeOperationID == operationID else { return }
                if cancelledOpenOperations.contains(operationID) { throw CancellationError() }
                currentStage = .completed; stageMessage = "Opened \(app.bundleID)."
                container.record(OperationResult(operationID: operationID, stage: .completed, message: stageMessage, completedAt: .now, failureLogPath: nil))
            } catch is CancellationError {
                guard activeOperationID == operationID else { return }
                await finishOpenCancellation(operationID: operationID, projectID: nil, message: "Opening \(app.bundleID) was cancelled.", original: originalResult)
            } catch {
                if cancelledOpenOperations.contains(operationID) || activeOperationID != operationID {
                    if activeOperationID == operationID {
                        await finishOpenCancellation(operationID: operationID, projectID: nil, message: "Opening \(app.bundleID) was cancelled.", original: originalResult)
                    }
                    return
                }
                await reportOpenFailure(error, operationID: operationID, device: device, bundleID: app.bundleID, original: originalResult)
                guard activeOperationID == operationID, !cancelledOpenOperations.contains(operationID) else { return }
                await refreshInstalledApps(showAlert: false)
                if activeOperationID == operationID, cancelledOpenOperations.contains(operationID) {
                    await finishOpenCancellation(operationID: operationID, projectID: nil, message: "Opening \(app.bundleID) was cancelled.", original: originalResult)
                }
            }
        }
    }

    private func saveProjectFailureLog() {
        let candidateFailure = addProjectFailureDiagnostic.failureID == nil
            ? projectModel.addFailure ?? projectModel.failure : projectModel.failure
        guard let failure = candidateFailure else { return }
        let failureID = failure.id
        let isAddFailure = projectModel.addFailureID == failureID
        if isAddFailure { addProjectFailureDiagnostic.associate(failureID: failureID) }
        else { projectFailureLogPath = nil }
        Task {
            let path = await container.saveDiagnosticLog(
                stage: .validating, message: failure.message, detail: failure.diagnostic,
                commandOutput: failure.output,
                context: LibraryFailureLogContext.projectUpdate(
                    projectPath: failure.projectPath,
                    commandSummary: failure.output == nil ? nil : .xcodebuild))
            if isAddFailure {
                guard projectModel.addFailureID == failureID else { return }
                addProjectFailureDiagnostic.save(path, for: failureID)
            } else {
                guard projectModel.failure?.id == failureID else { return }
                projectFailureLogPath = path
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                GroupBox {
                    DevicePickerView(viewModel: deviceModel, onRefresh: { inventory = nil }, onRefreshComplete: {
                        Task { await container.persistDeviceSelection(); await refreshInstalledApps() }
                    })
                    .disabled(runningProjectID != nil || recoveryPending)
                }
                .padding(10)
                Divider()
                InstalledAppsView(device: deviceModel.selectedDevice, observation: inventory,
                                  isRefreshing: inventoryRefreshFlow.isRefreshing || recoveryPending,
                                  selectedBundleID: selection.selectedAppBundleID,
                                  qaSampleInventory: showsQAInstalledApps,
                                  onSelectApp: selectInstalledApp,
                                  onRefresh: { Task { await refreshInstalledApps(showAlert: true) } })
                List(selection: Binding(
                    get: { selection.selectedProjectID },
                    set: { if let projectID = $0 { selection.selectProject(projectID) } }
                )) {
                    Section("Projects") {
                        ForEach(projectModel.projects) { project in
                            TimelineView(.periodic(from: .now, by: 10)) { timeline in
                                Button {
                                    selection.selectProject(project.id)
                                } label: {
                                    HStack {
                                        RoundedRectangle(cornerRadius: 1)
                                            .fill(selection.selectedProjectID == project.id ? Color.accentColor : .clear)
                                            .frame(width: 3)
                                        Label(project.name, systemImage: "hammer.circle")
                                            .fontWeight(selection.selectedProjectID == project.id ? .semibold : .regular)
                                        Spacer(minLength: 2)
                                        Circle().fill(projectInventoryColor(project, now: timeline.date)).frame(width: 7, height: 7)
                                            .accessibilityLabel(projectInventoryLabel(project, now: timeline.date))
                                    }
                                    .padding(.horizontal, 5)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .background(selection.selectedProjectID == project.id ? Color.accentColor.opacity(0.28) : .clear)
                                }
                                .buttonStyle(.plain)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                                .accessibilityAddTraits(selection.selectedProjectID == project.id ? .isSelected : [])
                                .tag(project.id)
                                .contextMenu { Button("Remove Project", role: .destructive) { selection.selectProject(project.id); removeSelected() } }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                Spacer(minLength: 4)
                AddProjectView(model: projectModel, failureLogPath: addProjectFailureDiagnostic.path,
                               onShowFailureDetails: { revealLog(path: addProjectFailureDiagnostic.path) })
                    .disabled(runningProjectID != nil || recoveryPending)
                    .padding(12)
            }
            .frame(minWidth: 250)
        } detail: {
            VStack(spacing: 0) {
                if let project = selectedProject {
                    projectRow(project)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(24)
                } else if let app = selectedInstalledApp {
                    TimelineView(.periodic(from: .now, by: 10)) { timeline in
                        unmanagedAppDetail(app, now: timeline.date)
                    }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(32)
                } else {
                    noSelectionDetail
                }
                activityView
            }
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
        .onChange(of: projectModel.addStatus) { _, status in
            if status == .adding { addProjectFailureDiagnostic.beginAdd() }
        }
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
        .onChange(of: selection.inspectedIdentities) { _, identifiers in
            selection.receiveInspectedIdentities(identifiers, projects: projectModel.projects)
        }
        .task(id: projectModel.projects.map { "\($0.id)-\($0.bookmark.displayPath)-\($0.bookmark.data.base64EncodedString())-\($0.buildSettings.scheme)-\($0.buildSettings.configuration)-\(String(describing: projectModel.updateChecks[$0.id]))-\(String(describing: projectModel.inspections[$0.id]))" }.joined()) {
            var inspectedIdentifiers: [UUID: String] = [:]
            for project in projectModel.projects {
                let inspectedBundleID = await projectModel.bundleIdentifier(for: project)
                guard !Task.isCancelled else { return }
                if let inspectedBundleID {
                    inspectedIdentifiers[project.id] = inspectedBundleID
                }
            }
            guard !Task.isCancelled else { return }
            selection.receiveInspectedIdentities(inspectedIdentifiers, projects: projectModel.projects)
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
            Task { await container.persistDeviceSelection() }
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

    static func canConfirmRemoval(recovery: InstalledAppRecovery, selectedDeviceID: String?, pendingRequest: BuildRequest?, operationActive: Bool = false) -> Bool {
        guard !operationActive else { return false }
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
        ActivityView(stage: currentStage, message: stageMessage, result: container.lastOperation, activeOperationID: activityOperationID,
                     error: nil, onRevealLog: { revealLog() }, onDismissError: {},
                     onReviewInstalledApps: { openRecoveryReview() },
                     canReviewInstalledApps: recovery != nil && selectedRecoveryBundleID == nil && recovery?.recovery.deviceID == deviceModel.selectedDeviceID,
                     recoveryBusy: recoveryPending,
                     recoveryBusyMessage: recoveryBusyMessage,
                     recoveryCancellationPending: recoveryCancellationPending,
                     onCancelRecovery: { cancel() })
    }

    private var recoveryBusyMessage: String {
        recoveryCancellationPending ? "Cancelling…" : "Removing, verifying, and resuming installation…"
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
                       canCancel: activeOperationID != nil, isBusy: runningProjectID != nil || recoveryPending,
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
        let operationID = UUID(); activeOperationID = operationID; activityOperationID = operationID
        let task = Task {
            defer { cancelledOpenOperations.remove(operationID); if activeOperationID == operationID { runningProjectID = nil; activeOperationID = nil; activeAction = nil; if action == .open { openTask = nil } } }
            var originalResult: OperationResult?
            do {
                if action == .open {
                    currentStage = .validating; stageMessage = "Checking the selected iPhone and last AppShelf installation…"
                    originalResult = try await container.store.load().lastOperation
                    guard activeOperationID == operationID else { return }
                    if cancelledOpenOperations.contains(operationID) { throw CancellationError() }
                    try await container.coordinator.open(project: project, operationID: operationID, device: device) { stage, message in await MainActor.run { if activeOperationID == operationID { currentStage = stage; stageMessage = message } } }
                    guard activeOperationID == operationID else { return }
                    if cancelledOpenOperations.contains(operationID) { throw CancellationError() }
                    currentStage = .completed; stageMessage = "Opened \(project.name)."
                    container.record(OperationResult(operationID: operationID, stage: .completed, message: stageMessage, completedAt: .now, failureLogPath: nil, projectID: project.id))
                } else {
                    let resolved = try ProjectBookmarkAccess.resolve(project.bookmark)
                    let access = resolved.url.startAccessingSecurityScopedResource(); defer { if access { resolved.url.stopAccessingSecurityScopedResource() } }
                    let request = BuildRequest(operationID: operationID, project: project, projectURL: resolved.url,
                                               derivedDataURL: BuildCoordinator.derivedDataDirectory(for: project), destinationDeviceID: device.id)
                    let kind: OperationKind = action == .build ? .buildAndInstall : .renewAndInstall
                    operationRequest = request; operationKind = kind; operationDevice = device
                    let outcome = try await container.coordinator.run(request, operationKind: kind, device: device) { stage, message in await MainActor.run { if activeOperationID == operationID { currentStage = stage; stageMessage = message } } }
                    guard activeOperationID == operationID else { return }
                    container.record(outcome.result); operationRequest = nil; operationKind = nil; operationDevice = nil
                    await projectModel.load()
                    guard activeOperationID == operationID else { return }
                    await refreshInstalledApps()
                }
            } catch is CancellationError {
                if action != .open {
                    await projectModel.load()
                }
                guard activeOperationID == operationID else { return }
                currentStage = .cancelled; stageMessage = "Operation cancelled; no later stage was started."
                let cancelledResult = OperationResult(operationID: operationID, stage: .cancelled, message: stageMessage,
                    completedAt: .now, failureLogPath: nil, projectID: project.id)
                if action != .open {
                    let saved = try? await container.store.load().lastOperation
                    guard activeOperationID == operationID else { return }
                    if let saved, saved.operationID == operationID, saved.stage == .cancelled {
                        container.record(saved)
                        currentStage = saved.stage
                        stageMessage = saved.message
                    } else { container.record(cancelledResult) }
                    return
                }
                await finishOpenCancellation(operationID: operationID, projectID: project.id, message: stageMessage, original: originalResult)
            } catch {
                if action == .open {
                    guard activeOperationID == operationID else { return }
                    if cancelledOpenOperations.contains(operationID) {
                        await finishOpenCancellation(operationID: operationID, projectID: project.id, message: "Operation cancelled; no later stage was started.", original: originalResult)
                        return
                    }
                    await reportOpenFailure(error, operationID: operationID, device: device, projectID: project.id, bundleID: project.lastInstallation?.bundleID, original: originalResult)
                    return
                }
                let savedSnapshot = try? await container.store.load()
                await projectModel.load()
                guard activeOperationID == operationID else { return }
                let savedResult = savedSnapshot?.lastOperation
                let currentResult = savedResult?.operationID == operationID ? savedResult : nil
                if let currentResult { container.record(currentResult) }
                currentStage = .failed
                stageMessage = (error as? OperationError)?.userMessage ?? "AppShelf could not complete the operation."
                let availableRecovery = await container.coordinator.recovery(for: operationID)
                guard activeOperationID == operationID else { return }
                if let opError = error as? OperationError {
                    let recoveryStep = currentResult?.inventoryRefreshFailure ?? (opError.category == .freeAccountAppLimit && availableRecovery == nil
                        ? "Reconnect the iPhone and refresh its installed apps. AppShelf did not make any removal available."
                        : opError.nextStep
                    )
                    if let availableRecovery {
                        self.recovery = RecoverySheetState(recovery: availableRecovery)
                    }
                    alertState = AppShelfAlert(title: "Operation failed", message: opError.userMessage, nextStep: recoveryStep, logPath: currentResult?.failureLogPath,
                                               recoveryOperationID: opError.category == .freeAccountAppLimit ? availableRecovery?.operationID : nil)
                } else { alertState = AppShelfAlert(title: "Operation failed", message: "AppShelf could not complete the operation.", nextStep: "Review the activity details and try again.", logPath: currentResult?.failureLogPath) }
                if let selectedDevice = deviceModel.selectedDevice, selectedDevice.id == device.id {
                    let observation = await container.installedAppsObservation(
                        on: selectedDevice,
                        refreshFailed: currentResult?.inventoryRefreshFailure != nil
                    )
                    guard activeOperationID == operationID, deviceModel.selectedDeviceID == device.id else { return }
                    inventory = observation
                }
            }
        }
        if action == .open { openTask = task }
    }

    private func finishOpenCancellation(operationID: UUID, projectID: UUID?, message: String, original: OperationResult?) async {
        guard activeOperationID == operationID else { return }
        currentStage = .cancelled; stageMessage = message
        let result = OperationResult(operationID: operationID, stage: .cancelled, message: message, completedAt: .now, failureLogPath: nil, projectID: projectID)
        do {
            let saved = try await OpenResultFinalization.finalize(result, store: container.store, replacing: original)
            guard activeOperationID == operationID else { return }
            if let saved { container.record(saved) }
        } catch {
            let snapshot = try? await container.store.load()
            guard activeOperationID == operationID else { return }
            if snapshot == nil || OpenResultFinalization.matches(snapshot?.lastOperation, original: original) || snapshot?.lastOperation?.operationID == operationID {
                container.record(result)
            }
        }
    }

    private func reportOpenFailure(_ error: Error, operationID: UUID, device: DeviceSelection, projectID: UUID? = nil, bundleID: String? = nil, original: OperationResult?) async {
        guard activeOperationID == operationID, !cancelledOpenOperations.contains(operationID) else { return }
        let operationError = error as? OperationError
        let commandFailure = error as? DeviceServiceCommandFailure
        let failureMessage = operationError?.category == .launch ? "AppShelf could not open the app." : (operationError?.userMessage ?? "AppShelf could not open the app.")
        let failureStage = currentStage
        let logPath = await container.saveDiagnosticLog(stage: failureStage, message: failureMessage,
            detail: operationError?.diagnostic ?? error.localizedDescription,
            commandOutput: operationError?.failureCommandOutput ?? commandFailure?.output,
            context: FailureLogContext(operationKind: .open, category: operationError?.failureLogCategory ?? commandFailure?.category ?? .operationFailure,
                device: FailureDeviceContext(name: device.name, identifier: device.id),
                commandSummary: operationError?.failureCommandSummary ?? commandFailure?.summary,
                sensitivePaths: operationError?.failureSensitivePaths ?? commandFailure?.sensitivePaths ?? []), operationID: operationID)
        guard activeOperationID == operationID else { return }
        if cancelledOpenOperations.contains(operationID) {
            await finishOpenCancellation(operationID: operationID, projectID: projectID, message: bundleID.map { "Opening \($0) was cancelled." } ?? "Operation cancelled; no later stage was started.", original: original)
            return
        }
        currentStage = .failed
        stageMessage = failureMessage
        container.record(OperationResult(operationID: operationID, stage: .failed, message: failureMessage, completedAt: .now, failureLogPath: logPath, projectID: projectID))
        alertState = AppShelfAlert(title: "Could not open app", message: failureMessage,
            nextStep: operationError?.nextStep ?? "Refresh installed apps and try again.", logPath: logPath)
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
        guard !recoveryCancellationPending else { return }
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
        if recoveryTask != nil {
            cancelRecoveryWork(reason: recoveryPending ? "Recovery cancelled; removal may have started. Refresh installed apps to verify." : "Installation retry cancelled; the selected app was removed.")
            return
        }
        guard let activeOperationID else { return }
        if activeAction == .open { cancelledOpenOperations.insert(activeOperationID) }
        if recoveryPending { recoveryTask?.cancel() }
        Task { await container.coordinator.cancel(operationID: activeOperationID) }
    }
    private func removeSelected() { guard runningProjectID == nil, !recoveryPending, let id = selection.selectedProjectID, let project = container.projects.projects.first(where: { $0.id == id }) else { return }; Task { await container.projects.remove(project) } }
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
        guard !recoveryCancellationPending else { return }
        let operationID = activeOperationID ?? recovery?.recovery.operationID
        if activeAction == .open, let operationID { cancelledOpenOperations.insert(operationID) }
        let hadActiveWork = recoveryPending || activeOperationID != nil
        let cancelledDeviceID = deviceModel.selectedDeviceID
        let cancelledDevice = operationDevice ?? deviceModel.selectedDevice
        let cancellingOpen = activeAction == .open
        let pendingTask = cancellingOpen ? openTask : recoveryTask
        let originalResult = container.lastOperation?.operationID == operationID ? container.lastOperation : nil
        let projectID = operationRequest?.project.id ?? runningProjectID ?? (originalResult?.operationID == operationID ? originalResult?.projectID : nil)
        let inventoryRequestID = inventoryRefreshFlow.requestID
        if hadActiveWork { recoveryTaskID = nil }
        if !cancellingOpen { pendingTask?.cancel() }
        recoveryTask = nil
        recoveryPending = hadActiveWork && operationID != nil
        if !recoveryPending { runningProjectID = nil }
        if !cancellingOpen { activeOperationID = nil; activeAction = nil }
        operationRequest = nil
        operationKind = nil
        operationDevice = nil
        recovery = nil
        selectedRecoveryBundleID = nil
        confirmationApp = nil
        showRecoveryReview = false
        if hadActiveWork {
            activityOperationID = operationID
            currentStage = .cancelled
            stageMessage = reason
        }
        if hadActiveWork, let operationID {
            let cancellationID = UUID()
            recoveryTaskID = cancellationID
            recoveryCancellationPending = true
            Task {
                defer {
                    if recoveryTaskID == cancellationID {
                        recoveryCancellationPending = false
                        recoveryPending = false
                        runningProjectID = nil
                        recoveryTask = nil
                        recoveryTaskID = nil
                    }
                }
                await container.coordinator.cancel(operationID: operationID)
                await pendingTask?.value
                let cancelledResult = OperationResult(operationID: operationID, stage: .cancelled,
                    message: reason, completedAt: .now, failureLogPath: nil, projectID: projectID)
                let result = cancellingOpen ? nil : await RetryResultFinalization.finalize(cancelledResult, store: container.store, replacing: originalResult)
                guard recoveryTaskID == cancellationID, activeOperationID == nil else { return }
                if let result {
                    container.record(result)
                    currentStage = result.stage
                    stageMessage = result.message
                }
                if !cancellingOpen {
                    await projectModel.load()
                    guard recoveryTaskID == cancellationID, activeOperationID == nil else { return }
                }
                guard recoveryTaskID == cancellationID, inventoryRefreshFlow.requestID == inventoryRequestID, deviceModel.selectedDeviceID == cancelledDeviceID,
                      let device = cancelledDevice, device.id == cancelledDeviceID else { return }
                let observation = await container.installedAppsObservation(on: device)
                guard recoveryTaskID == cancellationID, inventoryRefreshFlow.requestID == inventoryRequestID, deviceModel.selectedDeviceID == cancelledDeviceID else { return }
                inventory = observation
            }
        }
    }

    private func confirmRemoval() {
        guard runningProjectID == nil, !recoveryPending,
              let recovery, let selectedRecoveryBundleID,
              let currentDeviceID = deviceModel.selectedDeviceID,
              Self.canConfirmRemoval(recovery: recovery.recovery, selectedDeviceID: currentDeviceID,
                                     pendingRequest: operationRequest, operationActive: runningProjectID != nil || recoveryPending) else {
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
            guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
            do {
                _ = try await container.coordinator.confirmRemoval(operationID: operationID, currentDeviceID: currentDeviceID, bundleID: selectedRecoveryBundleID, confirmed: true)
                guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                guard let request = operationRequest, let operationKind, let device = operationDevice,
                      device.id == currentDeviceID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                if let selectedDevice = deviceModel.selectedDevice, selectedDevice.id == currentDeviceID {
                    let observation = await container.installedAppsObservation(on: selectedDevice)
                    guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    inventory = observation
                }
                guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                self.recovery = nil
                self.selectedRecoveryBundleID = nil
                recoveryPending = false
                currentStage = .validating
                stageMessage = "Retrying installation…"
                runningProjectID = request.project.id
                activeOperationID = operationID
                activityOperationID = operationID
                activeAction = operationKind == .renewAndInstall ? .renew : .build
                retryStarted = true
                var markerSaved = false
                let originalResult = container.lastOperation
                do {
                    let pendingResult = OperationResult(operationID: operationID, stage: .validating,
                        message: "Retrying installation…", completedAt: .now, failureLogPath: nil, projectID: request.project.id)
                    do {
                        _ = try await container.store.update { snapshot in
                            guard snapshot.lastOperation == nil || RetryResultFinalization.matchesOriginalFailure(snapshot.lastOperation, original: originalResult, operationID: operationID) else {
                                throw OperationError.persistenceFailed("The operation state changed before retrying.")
                            }
                            snapshot.lastOperation = pendingResult
                        }
                    }
                    catch { throw OperationError.persistenceFailed("Could not save the retry state.") }
                    markerSaved = true
                    guard !Task.isCancelled, recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    container.record(pendingResult)
                    let outcome = try await container.coordinator.retryInstallation(request, operationID: operationID,
                        operationKind: operationKind, device: device) { stage, message in
                            await MainActor.run { if activeOperationID == operationID { currentStage = stage; stageMessage = message } }
                        }
                    guard !Task.isCancelled, recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    container.record(outcome.result)
                    operationRequest = nil; self.operationKind = nil; operationDevice = nil
                    await projectModel.load()
                    guard !Task.isCancelled, recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    await refreshInstalledApps()
                } catch is CancellationError {
                    guard recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    let savedCancellation = try? await container.store.load().lastOperation
                    guard recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    let cancelledResult = OperationResult(operationID: operationID, stage: .cancelled,
                        message: savedCancellation.flatMap { $0.operationID == operationID && $0.stage == .cancelled ? $0.message : nil } ?? "Operation cancelled; no later stage was started.", completedAt: .now, failureLogPath: nil, projectID: request.project.id)
                    let result = await RetryResultFinalization.finalize(cancelledResult, store: container.store, replacing: originalResult)
                    guard recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    if let result {
                        container.record(result)
                        currentStage = result.stage
                        stageMessage = result.message
                    }
                    operationRequest = nil; self.operationKind = nil; operationDevice = nil
                    await projectModel.load()
                } catch {
                    let snapshot = try? await container.store.load()
                    guard !Task.isCancelled, recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    let retryResult = markerSaved ? snapshot?.lastOperation.flatMap { $0.operationID == operationID && $0.stage != .validating ? $0 : nil } : nil
                    let failedResult = retryResult ?? OperationResult(operationID: operationID, stage: .failed,
                        message: (error as? OperationError)?.userMessage ?? "AppShelf could not complete the operation.", completedAt: .now, failureLogPath: nil, projectID: request.project.id)
                    let persistedResult: OperationResult?
                    if let retryResult { persistedResult = retryResult }
                    else if markerSaved { persistedResult = await RetryResultFinalization.finalize(failedResult, store: container.store) }
                    else { persistedResult = failedResult }
                    guard !Task.isCancelled, recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    container.record(persistedResult ?? failedResult)
                    await projectModel.load()
                    guard !Task.isCancelled, recoveryTaskID == taskID, activeOperationID == operationID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    currentStage = .failed
                    let opError = error as? OperationError
                    stageMessage = (persistedResult ?? failedResult).message
                    operationRequest = nil; self.operationKind = nil; operationDevice = nil
                    alertState = AppShelfAlert(title: "Operation failed", message: stageMessage,
                        nextStep: opError?.nextStep ?? "Review the activity details and try again.",
                        logPath: persistedResult?.failureLogPath)
                }
            } catch {
                guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                if let recoveryDevice = operationDevice, recoveryDevice.id == currentDeviceID {
                    let observation = await container.installedAppsObservation(on: recoveryDevice, refreshFailed: true)
                    guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
                    inventory = observation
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
                guard !Task.isCancelled, recoveryTaskID == taskID, deviceModel.selectedDeviceID == currentDeviceID else { return }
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
