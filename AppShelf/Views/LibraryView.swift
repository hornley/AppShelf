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
    @State private var errorMessage: String?
    @State private var appObservation = InstalledAppsObservationState()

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
                    Text("Your local Xcode project library")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                AddProjectView(model: projectModel).disabled(runningProjectID != nil)
                    .keyboardShortcut("n", modifiers: [.command])
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            Divider()
            DevicePickerView(viewModel: deviceModel, onRefresh: {
                appObservation.invalidate()
            }, onRefreshComplete: {
                Task { await container.persistDeviceSelection(); await refreshInstalledApps() }
            })
                .disabled(runningProjectID != nil)
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(.bar)
                .onChange(of: container.devices.selectedDeviceID) { _, _ in
                    appObservation.invalidate()
                    Task { await container.persistDeviceSelection() }
                }
            Divider()
            if projectModel.projects.isEmpty {
                ContentUnavailableView {
                    Label("No projects yet", systemImage: "folder.badge.plus")
                } description: {
                    Text("Add an Xcode project or workspace to keep its scheme and device installation details together.")
                } actions: {
                    AddProjectView(model: projectModel).disabled(runningProjectID != nil)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedProjectID) {
                    ForEach(projectModel.projects) { project in
                        ProjectRowView(project: project, device: deviceModel.selectedDevice,
                                       lastOperation: container.lastOperation,
                                       appObservation: appObservation.observation,
                                       isRunning: runningProjectID == project.id,
                                       stage: currentStage, stageMessage: stageMessage,
                                       canCancel: activeAction != .open,
                                       isBusy: runningProjectID != nil,
                                       onSettings: { settingsProject = project },
                                       onLocate: { locate(project) },
                                       onOpen: { operate(project, action: .open) },
                                       onBuild: { operate(project, action: .build) },
                                       onRenew: { operate(project, action: .renew) },
                                       onCancel: { cancel(project) })
                            .tag(project.id)
                            .listRowSeparator(.visible)
                    }
                    .onDeleteCommand { removeSelected() }
                }
                .listStyle(.inset)
            }
            ActivityView(stage: currentStage, message: stageMessage,
                         result: container.lastOperation, error: errorMessage,
                         onRevealLog: revealLog, onDismissError: { errorMessage = nil })
        }
        .alert("AppShelf", isPresented: Binding(get: { container.projects.message != nil }, set: { if !$0 { container.projects.message = nil } })) {
            Button("OK", role: .cancel) { container.projects.message = nil }
        } message: { Text(container.projects.message ?? "") }
        .sheet(item: $settingsProject) { project in
            ProjectSettingsView(model: projectModel, project: project)
        }
        .task(id: deviceModel.selectedDeviceID) { await refreshInstalledApps() }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            appObservation.invalidate()
            Task { await deviceModel.refresh(); await container.persistDeviceSelection(); await refreshInstalledApps() }
        }
    }

    private enum Action: Equatable { case open, build, renew }

    private func locate(_ project: TrustedProject) {
        guard let url = ProjectBookmarkAccess.chooseProject() else { return }
        Task { _ = await container.projects.locate(project, at: url) }
    }

    private func operate(_ project: TrustedProject, action: Action) {
        guard runningProjectID == nil else { return }
        guard let device = deviceModel.selectedDevice else {
            errorMessage = "Choose and refresh a paired iPhone before starting an operation."; return
        }
        if action != .open && !project.trustedForBuildScripts {
            errorMessage = "Open project details and acknowledge that Xcode build scripts can run before building."; return
        }
        errorMessage = nil
        runningProjectID = project.id
        let operationID = UUID()
        activeOperationID = operationID
        activeAction = action
        Task {
            defer { runningProjectID = nil; activeOperationID = nil; activeAction = nil }
            do {
                if action == .open {
                    currentStage = .validating
                    stageMessage = "Checking the selected iPhone and last AppShelf installation…"
                    try await container.coordinator.open(project: project, device: device) { stage, message in
                        await MainActor.run { currentStage = stage; stageMessage = message }
                    }
                    let result = OperationResult(operationID: UUID(), stage: .completed,
                                                 message: stageMessage, completedAt: Date(), failureLogPath: nil)
                    container.record(result)
                } else {
                    let resolved = try ProjectBookmarkAccess.resolve(project.bookmark)
                    let access = resolved.url.startAccessingSecurityScopedResource()
                    defer { if access { resolved.url.stopAccessingSecurityScopedResource() } }
                    let request = BuildRequest(operationID: operationID, project: project, projectURL: resolved.url,
                        derivedDataURL: BuildCoordinator.derivedDataDirectory(for: project), destinationDeviceID: device.id)
                    let outcome = try await container.coordinator.run(request, device: device) { stage, message in
                        await MainActor.run { currentStage = stage; stageMessage = message }
                    }
                    container.record(outcome.result)
                await projectModel.load()
                await container.refreshOperation()
                    await refreshInstalledApps()
                }
            } catch {
                await container.refreshOperation()
                errorMessage = error.localizedDescription
                currentStage = error is CancellationError ? .cancelled : .failed
                stageMessage = error is CancellationError ? "Operation cancelled; no later stage was started." : error.localizedDescription
            }
        }
    }

    private func cancel(_ project: TrustedProject) {
        guard runningProjectID == project.id else { return }
        // Coordinator owns the operation UUID for builds; the active request ID is tracked in the row action.
        if let activeOperationID { Task { await container.coordinator.cancel(operationID: activeOperationID) } }
    }

    private func removeSelected() {
        guard runningProjectID == nil, let id = selectedProjectID,
              let project = container.projects.projects.first(where: { $0.id == id }) else { return }
        container.projects.remove(project)
    }

    private func revealLog() {
        guard let path = container.lastOperation?.failureLogPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func refreshInstalledApps() async {
        guard let device = deviceModel.selectedDevice,
              device.lastObservation?.connectionState == .connected else {
            appObservation.invalidate()
            return
        }
        let requestID = appObservation.begin(deviceID: device.id)
        do {
            let apps = try await container.installedApps(on: device)
            appObservation.complete(requestID: requestID, deviceID: device.id, selectedDeviceID: deviceModel.selectedDeviceID,
                                    apps: apps, observedAt: Date())
        } catch {
            appObservation.fail(requestID: requestID, deviceID: device.id, selectedDeviceID: deviceModel.selectedDeviceID)
        }
    }
}

struct InstalledAppsObservation: Sendable {
    let deviceID: String
    let requestID: UUID
    let apps: [DeviceApp]
    let observedAt: Date

    func provenanceState(record: InstallationProvenance?, selectedDeviceID: String?, now: Date = .now) -> ProvenanceState {
        guard let record else { return .none }
        let age = now.timeIntervalSince(observedAt)
        let isCurrent = deviceID == selectedDeviceID && age >= 0 && age < 120
        guard isCurrent else {
            return ProvenancePolicy.state(record: record, selectedDeviceID: selectedDeviceID,
                                           observedDeviceID: deviceID, observationIsCurrent: false)
        }
        guard apps.contains(where: { $0.bundleID == record.bundleID }) else {
            return .uncertain("The last AppShelf bundle ID was not found on the selected iPhone.")
        }
        return ProvenancePolicy.state(record: record, selectedDeviceID: selectedDeviceID,
                                       observedDeviceID: deviceID, observationIsCurrent: true)
    }
}

struct InstalledAppsObservationState {
    private(set) var observation: InstalledAppsObservation?
    private var currentRequestID = UUID()

    mutating func begin(deviceID: String) -> UUID {
        currentRequestID = UUID()
        observation = nil
        return currentRequestID
    }

    mutating func invalidate() {
        currentRequestID = UUID()
        observation = nil
    }

    mutating func complete(requestID: UUID, deviceID: String, selectedDeviceID: String?, apps: [DeviceApp], observedAt: Date) {
        guard requestID == currentRequestID, selectedDeviceID == deviceID else { return }
        observation = InstalledAppsObservation(deviceID: deviceID, requestID: requestID, apps: apps, observedAt: observedAt)
    }

    mutating func fail(requestID: UUID, deviceID: String, selectedDeviceID: String?) {
        guard requestID == currentRequestID, selectedDeviceID == deviceID else { return }
        observation = nil
    }
}
