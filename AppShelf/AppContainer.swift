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
    private var deviceObservation: AnyCancellable?
    @Published private(set) var lastOperation: OperationResult?

    init() {
        let store = ProjectLibraryStore()
        let runner = ProcessCommandRunner()
        let deviceService = PairedDeviceService(commandRunner: runner)
        self.deviceService = deviceService
        let inspector = XcodeProjectInspector(commandRunner: runner)
        self.store = store
        self.projects = ProjectLibraryViewModel(store: store, inspector: inspector)
        self.devices = DevicePickerViewModel(service: deviceService)
        self.coordinator = BuildCoordinator(
            library: store, deviceService: deviceService,
            builder: XcodeAppBuilder(commandRunner: runner),
            artifactInspector: AppArtifactInspector(profileDecoder: ProfileDecoder(commandRunner: runner)),
            logStore: FailureLogStore(directoryURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AppShelf/Logs", isDirectory: true))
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
        } catch { projects.message = error.localizedDescription }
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

    func installedApps(on device: DeviceSelection) async throws -> [DeviceApp] {
        try await deviceService.listApps(deviceID: device.id)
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
