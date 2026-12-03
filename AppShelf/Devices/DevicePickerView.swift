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
                Button("Refresh") {
                    onRefresh?()
                    Task {
                        await viewModel.refresh()
                        onRefreshComplete?()
                    }
                }
                .disabled(viewModel.isRefreshing)
            }

            if let device = viewModel.selectedDevice {
                Label(device.name, systemImage: device.lastObservation?.connectionState == .connected ? "iphone.gen3" : "iphone.gen3.slash")
                if let observation = device.lastObservation {
                    let state = observation.connectionState == .connected ? "Last observed connected" : "Last observed disconnected"
                    Text("\(state) · observed \(observation.observedAt.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                    if let transport = observation.transport {
                        Text("Transport reported by Xcode: \(transport)").foregroundStyle(.secondary)
                    }
                }
            } else if !viewModel.devices.isEmpty {
                Text("Choose a paired iPhone before continuing.").foregroundStyle(.secondary)
            } else {
                Text("No paired iPhone is available. Pair or reconnect the device in Xcode, then refresh.")
                    .foregroundStyle(.secondary)
            }

            if let error = viewModel.refreshError {
                Text("Refresh failed at \((viewModel.refreshErrorAt ?? .now).formatted(date: .abbreviated, time: .shortened)). Showing the last observed device state as stale. \(error)")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Device refresh failed. Last observation is stale. \(error)")
            }
        }
    }
}
