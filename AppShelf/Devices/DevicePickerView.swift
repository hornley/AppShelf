import SwiftUI

struct DevicePickerView: View {
    @ObservedObject var viewModel: DevicePickerViewModel
    var onRefresh: (() -> Void)? = nil
    var onRefreshComplete: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Paired iPhone", selection: $viewModel.selectedDeviceID) {
                    Text("Choose a device").tag(String?.none)
                    ForEach(viewModel.devices) { device in
                        Text(device.name).tag(Optional(device.id))
                    }
                }
                Button(action: {
                    onRefresh?()
                    Task {
                        await viewModel.refresh()
                        onRefreshComplete?()
                    }
                }, label: {
                    Image(systemName: "arrow.clockwise")
                })
                .accessibilityLabel("Refresh paired devices")
                .help("Refresh paired devices")
                .disabled(viewModel.isRefreshing)
            }

            if let device = viewModel.selectedDevice {
                HStack(spacing: 8) {
                    Image(systemName: device.lastObservation?.connectionState.allowsDeviceOperations == true ? "iphone.gen3" : "iphone.gen3.slash")
                        .accessibilityHidden(true)
                        .foregroundStyle(device.lastObservation?.connectionState.allowsDeviceOperations == true ? Color.primary : Color.secondary)
                    Text(device.name)
                    if let transportSymbol = transportSymbol(for: device.lastObservation?.transport) {
                        Image(systemName: transportSymbol)
                            .accessibilityLabel(transportLabel(for: device.lastObservation?.transport))
                    }
                }
                Text(connectionAccessibilityLabel(for: device.lastObservation?.connectionState))
                    .foregroundStyle(.secondary)
                if let observation = device.lastObservation {
                    let observedDate = observation.observedAt.formatted(.dateTime.month(.abbreviated).day().year())
                    let observedTime = formattedObservationTime(observation.observedAt)
                    Text("Last observed \(observedDate) - \(observedTime)")
                        .accessibilityLabel("Last observed \(observedDate) - \(observedTime)")
                        .foregroundStyle(.secondary)
                }
            } else if !viewModel.devices.isEmpty {
                Text("Choose a paired iPhone before continuing.").foregroundStyle(.secondary)
            } else {
                Text("No paired iPhone is available. Pair or reconnect the device in Xcode, then refresh.")
                    .foregroundStyle(.secondary)
            }

            if let refreshErrorAt = viewModel.refreshErrorAt {
                Text("Device refresh failed at \(refreshErrorAt.formatted(date: .abbreviated, time: .shortened)). Showing the last observed device state as stale.")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Device refresh failed. Last observation is stale.")
            }
        }
    }

    private func transportSymbol(for transport: String?) -> String? {
        switch transport?.lowercased() {
        case "usb", "wired": "cable.connector"
        case "network", "localnetwork": "wifi"
        default: nil
        }
    }

    private func transportLabel(for transport: String?) -> String {
        switch transport?.lowercased() {
        case "usb": "USB connection"
        case "wired": "Wired connection"
        case "network", "localnetwork": "Network connection"
        default: ""
        }
    }

    private func formattedObservationTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func connectionAccessibilityLabel(for state: DeviceConnectionState?) -> String {
        switch state {
        case .connected: "Last observed connected"
        case .disconnected: "Last observed paired, not connected"
        case .unavailable: "Last observed unavailable"
        case nil: "Connection status unavailable"
        }
    }
}
