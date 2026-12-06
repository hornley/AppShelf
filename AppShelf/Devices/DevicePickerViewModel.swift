import Foundation
import Combine

@MainActor
final class DevicePickerViewModel: ObservableObject {
    @Published private(set) var devices: [DeviceSelection] = []
    @Published var selectedDeviceID: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var refreshError: String?
    @Published private(set) var refreshErrorAt: Date?
    private(set) var refreshFailureCommandSummary: FailureCommandSummary?
    private(set) var refreshFailureCommandOutput: CommandOutput?
    private(set) var refreshFailureSensitivePaths: [String] = []

    private let service: any DeviceService

    init(service: any DeviceService, devices: [DeviceSelection] = [], selectedDeviceID: String? = nil) {
        self.service = service
        self.devices = devices
        self.selectedDeviceID = selectedDeviceID
    }

    var selectedDevice: DeviceSelection? {
        devices.first { $0.id == selectedDeviceID }
    }

    func refresh(now: Date = Date()) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let refreshed = try await service.discoverPairedDevices()
            devices = refreshed.map { device in
                var observed = device
                observed.lastObservation = DeviceObservation(
                    observedAt: now,
                    connectionState: device.lastObservation?.connectionState ?? .unavailable,
                    transport: device.lastObservation?.transport,
                    isLocked: device.lastObservation?.isLocked
                )
                return observed
            }
            if let selectedDeviceID, !devices.contains(where: { $0.id == selectedDeviceID }) {
                self.selectedDeviceID = nil
            }
            refreshError = nil
            refreshErrorAt = nil
            refreshFailureCommandSummary = nil
            refreshFailureCommandOutput = nil
            refreshFailureSensitivePaths = []
        } catch {
            if error is CancellationError { return }
            // Keep the last observations and timestamp; the view labels them as stale.
            refreshError = error.localizedDescription
            refreshErrorAt = now
            let commandFailure = error as? DeviceServiceCommandFailure
            refreshFailureCommandSummary = commandFailure?.summary
            refreshFailureCommandOutput = commandFailure?.output
            refreshFailureSensitivePaths = commandFailure?.sensitivePaths ?? []
        }
    }
}
