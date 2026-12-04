import SwiftUI

struct InstalledAppsObservation: Equatable, Sendable {
    let deviceID: String
    let apps: [InstalledApp]
    let observedAt: Date
    let freshness: InstalledAppsFreshness
    let refreshFailed: Bool

    var isCurrent: Bool { freshness == .current && !refreshFailed }
    func status(for bundleID: String?, selectedDeviceID: String?, now: Date = .now) -> ProjectInventoryStatus {
        guard let bundleID, deviceID == selectedDeviceID else { return .unknown }
        let currentObservation = refreshed(at: now)
        let present = currentObservation.apps.contains { $0.bundleID == bundleID }
        switch currentObservation.freshness {
        case .current where !refreshFailed: return present ? .installedObserved : .absentObserved
        case .current, .stale: return present ? .lastObservedInstalled : .lastObservedAbsent
        case .unknown: return .unknown
        }
    }

    var label: String {
        switch freshness {
        case .current: return refreshFailed ? "Last observed" : "Current"
        case .stale: return "Last observed · stale"
        case .unknown: return "Unknown"
        }
    }
}

enum ProjectInventoryStatus: Equatable {
    case installedObserved
    case absentObserved
    case lastObservedInstalled
    case lastObservedAbsent
    case unknown
}

struct InstalledAppsView: View {
    let device: DeviceSelection?
    let observation: InstalledAppsObservation?
    let isRefreshing: Bool
    let onRefresh: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { timeline in
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Installed Apps", systemImage: "square.grid.2x2")
                        .font(.headline)
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                        .disabled(device == nil || isRefreshing)
                        .keyboardShortcut("r", modifiers: [.command])
                        .accessibilityLabel("Refresh installed apps for the selected iPhone")
                }
                if device != nil {
                    if let source = observation {
                        let observation = source.refreshed(at: timeline.date)
                        HStack(spacing: 10) {
                            Text("\(observation.apps.count) app\(observation.apps.count == 1 ? "" : "s")")
                            Text(observation.label).foregroundStyle(observation.isCurrent ? Color.secondary : Color.orange)
                            Text("Observed \(observation.observedAt.formatted(date: .abbreviated, time: .shortened))")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .accessibilityElement(children: .combine)
                        ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(observation.apps, id: \.bundleID) { app in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.displayName?.isEmpty == false ? app.displayName! : app.bundleID)
                                    .font(.callout.weight(.medium))
                                Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                                if let version = app.version, !version.isEmpty {
                                    Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
                                }
                                if let metadata = app.metadata {
                                    ForEach(metadata.keys.sorted(), id: \.self) { key in
                                        if let value = metadata[key], !value.isEmpty {
                                            Text("\(key): \(value)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .padding(.vertical, 2)
                        }
                        }
                        .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 150)
                    } else if isRefreshing {
                        ProgressView("Reading installed apps…")
                    } else {
                        Text("No successful observation for this iPhone. Refresh to check its installed apps.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Text("Inventory is observed separately from AppShelf installation records.")
                        .font(.caption).foregroundStyle(.tertiary)
                } else {
                    Text("Choose a paired iPhone to view its installed apps.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        }
    }
}

/// Compatibility state for in-flight UI refreshes and existing provenance tests.
struct InstalledAppsObservationState {
    private(set) var observation: InstalledAppsObservation?
    private var currentRequestID = UUID()

    mutating func begin(deviceID: String) -> UUID {
        currentRequestID = UUID(); observation = nil; return currentRequestID
    }

    mutating func invalidate() { currentRequestID = UUID(); observation = nil }

    mutating func complete(requestID: UUID, deviceID: String, selectedDeviceID: String?, apps: [DeviceApp], observedAt: Date) {
        guard requestID == currentRequestID, selectedDeviceID == deviceID else { return }
        observation = InstalledAppsObservation(deviceID: deviceID,
                                              apps: apps.map { InstalledApp(bundleID: $0.bundleID, displayName: $0.displayName, version: $0.version, metadata: $0.metadata) },
                                              observedAt: observedAt, freshness: .current, refreshFailed: false)
    }

    mutating func fail(requestID: UUID, deviceID: String, selectedDeviceID: String?) {
        guard requestID == currentRequestID, selectedDeviceID == deviceID else { return }
        observation = nil
    }
}

extension InstalledAppsObservation {
    func refreshed(at now: Date) -> InstalledAppsObservation {
        let freshness: InstalledAppsFreshness = refreshFailed ? .stale :
            (InstalledAppsPolicy.freshness(of: InstalledAppsSnapshot(observedAt: observedAt, apps: apps), now: now))
        return InstalledAppsObservation(deviceID: deviceID, apps: apps, observedAt: observedAt, freshness: freshness, refreshFailed: refreshFailed)
    }
    func provenanceState(record: InstallationProvenance?, selectedDeviceID: String?, now: Date = .now) -> ProvenanceState {
        ProvenancePolicy.state(record: record, selectedDeviceID: selectedDeviceID,
                               observedDeviceID: deviceID, observationIsCurrent: refreshed(at: now).isCurrent)
    }
}
