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
    var managedBundleIDs: Set<String> = []
    @Binding var selectedBundleID: String?
    let onRefresh: () -> Void

    static func visibleApps(_ apps: [InstalledApp], managedBundleIDs: Set<String>) -> [InstalledApp] {
        var seen = Set<String>()
        return apps.filter { !managedBundleIDs.contains($0.bundleID) && seen.insert($0.bundleID).inserted }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { timeline in
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("On this iPhone").font(.headline)
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                        .labelStyle(.iconOnly)
                        .disabled(device == nil || isRefreshing)
                        .keyboardShortcut("r", modifiers: [.command])
                        .accessibilityLabel("Refresh installed apps for the selected iPhone")
                }
                if device != nil {
                    if let source = observation {
                        let observation = source.refreshed(at: timeline.date)
                        let apps = Self.visibleApps(observation.apps, managedBundleIDs: managedBundleIDs)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Set(observation.apps.map(\.bundleID)).count) of 3 slots · \(observation.label)")
                                .font(.caption).foregroundStyle(observation.isCurrent ? Color.secondary : Color.orange)
                            Text("Observed \(observation.observedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if apps.isEmpty {
                            Text("No unmanaged apps observed").font(.caption).foregroundStyle(.secondary)
                        }
                        ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(apps, id: \.bundleID) { app in
                            Button {
                                selectedBundleID = app.bundleID
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.displayName?.isEmpty == false ? app.displayName! : app.bundleID).lineLimit(1)
                                    Text(app.bundleID).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                            .background(selectedBundleID == app.bundleID ? Color.accentColor.opacity(0.15) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                        }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                    } else if isRefreshing {
                        ProgressView("Reading installed apps…")
                    } else {
                        Text("Unknown inventory · refresh to check installed apps")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Choose a paired iPhone to view its installed apps.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxHeight: 300, alignment: .top)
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
