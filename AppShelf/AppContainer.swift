import Foundation
import SwiftUI
import Combine

@MainActor
final class AppContainer: ObservableObject {
    let store: ProjectLibraryStore
    let projects: ProjectLibraryViewModel
    @Published private(set) var devices: DevicePickerViewModel {
        didSet { observeDevices() }
    }
    let coordinator: BuildCoordinator
    private let deviceService: PairedDeviceService
    private let failureLogStore: FailureLogStore
    private var deviceObservation: AnyCancellable?
    @Published private(set) var lastOperation: OperationResult?

    init() {
        let store = ProjectLibraryStore()
        let runner = ProcessCommandRunner()
        let deviceService = PairedDeviceService(commandRunner: runner)
        self.deviceService = deviceService
        let failureLogStore = FailureLogStore(directoryURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppShelf/Logs", isDirectory: true))
        self.failureLogStore = failureLogStore
        let inspector = XcodeProjectInspector(commandRunner: runner)
        self.store = store
        self.projects = ProjectLibraryViewModel(store: store, inspector: inspector)
        self.devices = DevicePickerViewModel(service: deviceService)
        self.coordinator = BuildCoordinator(
            library: store, deviceService: deviceService,
            builder: XcodeAppBuilder(commandRunner: runner),
            artifactInspector: AppArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: runner)),
            logStore: failureLogStore
        )
        observeDevices()
    }

    func load() async {
        await projects.load()
        do {
            let snapshot = try await store.load()
            lastOperation = snapshot.lastOperation
            devices = DevicePickerViewModel(service: deviceService,
                                            devices: snapshot.selectedDevice.map { [$0] } ?? [],
                                            selectedDeviceID: snapshot.selectedDevice?.id)
        } catch { projects.reportLibraryLoadFailure(error) }
        await devices.refresh()
        await persistDeviceSelection()
    }

    func persistDeviceSelection() async {
        await projects.setSelectedDevice(devices.selectedDevice)
    }

    func record(_ result: OperationResult) {
        lastOperation = result
    }

    func refreshOperation() async {
        if let snapshot = try? await store.load() { lastOperation = snapshot.lastOperation }
    }

    /// Writes local redacted details for UI failures that occur outside a build operation.
    func saveDiagnosticLog(stage: OperationStage, message: String, detail: String?, commandOutput: CommandOutput? = nil,
                           context: FailureLogContext) async -> String? {
        let operationID = UUID()
        let logStore = failureLogStore
        return await Task.detached(priority: .utility) {
            return try? logStore.save(operationID: operationID, stage: stage,
                                      message: message, commandOutput: commandOutput, diagnostic: detail, context: context).path
        }.value
    }

    /// Queries exactly the selected device and persists only a successful result.
    /// A thrown refresh leaves the previous successful snapshot untouched.
    func refreshInstalledApps(on device: DeviceSelection, observedAt: Date? = nil) async throws -> InstalledAppsObservation {
        let apps = try await deviceService.listApps(deviceID: device.id)
        let successfulObservationTime = observedAt ?? .now
        let saved = try await store.recordInstalledApps(deviceID: device.id, apps: apps, observedAt: successfulObservationTime)
        guard let snapshot = saved.installedAppsByDeviceID[device.id] else {
            throw OperationError.persistenceFailed("The installed-app observation was not available after saving.")
        }
        return InstalledAppsObservation(deviceID: device.id, apps: snapshot.apps, observedAt: snapshot.observedAt,
                                        freshness: InstalledAppsPolicy.freshness(of: snapshot, now: successfulObservationTime),
                                        refreshFailed: false)
    }

    /// Loads only the selected device's successful cached snapshot.
    func installedAppsObservation(on device: DeviceSelection, now: Date = .now, refreshFailed: Bool = false) async -> InstalledAppsObservation? {
        guard let snapshot = try? await store.load().installedAppsByDeviceID[device.id] else { return nil }
        return InstalledAppsObservation(deviceID: device.id, apps: snapshot.apps, observedAt: snapshot.observedAt,
                                        freshness: InstalledAppsPolicy.freshness(of: snapshot, now: now),
                                        refreshFailed: refreshFailed || snapshot.isStale)
    }

    private func observeDevices() {
        deviceObservation = devices.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

private struct AppArtifactInspector: ArtifactInspector {
    var profileDecoder: ProfileDecoder
    func inspect(appURL: URL) async throws -> SignedArtifact {
        try await SignedArtifactInspector(profileDecoder: profileDecoder).inspect(appURL: appURL)
    }
}
