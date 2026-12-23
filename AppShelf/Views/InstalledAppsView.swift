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
#if DEBUG
    static let qaSampleApps = [
        InstalledApp(bundleID: "com.example.qa.weather", displayName: "QA Weather Sample"),
        InstalledApp(bundleID: "com.example.qa.notes", displayName: "QA Notes Sample")
    ]
#endif

    let device: DeviceSelection?
    let observation: InstalledAppsObservation?
    let isRefreshing: Bool
    let selectedBundleID: String?
    var qaSampleInventory = false
    let onSelectApp: (InstalledApp) -> Void
    let onRefresh: () -> Void

    static func visibleApps(_ apps: [InstalledApp]) -> [InstalledApp] {
        var seen = Set<String>()
        return apps.filter { seen.insert($0.bundleID).inserted }
    }

    private var refreshDisabled: Bool {
        if device == nil || isRefreshing { return true }
#if DEBUG
        return qaSampleInventory
#else
        return false
#endif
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
                        .disabled(refreshDisabled)
                        .keyboardShortcut("r", modifiers: [.command])
                        .accessibilityLabel("Refresh installed apps for the selected iPhone")
                }
                if qaSampleInventory {
#if DEBUG
                    Text("QA sample inventory · no device selected")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("QA sample inventory. No device selected.")
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Self.qaSampleApps, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
#else
                    EmptyView()
#endif
                } else if let device {
                    if let source = observation {
                        let observation = source.refreshed(at: timeline.date)
                        let apps = Self.visibleApps(observation.apps)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(apps.count) installed app\(apps.count == 1 ? "" : "s") · \(Self.inventoryLabel(observation, device: device, now: timeline.date))")
                                .font(.caption).foregroundStyle(observation.isCurrent ? Color.secondary : Color.orange)
                            Text("Observed \(observation.observedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if apps.isEmpty {
                            Text("No apps observed").font(.caption).foregroundStyle(.secondary)
                        }
                        ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(apps, id: \.bundleID) { app in appRow(app) }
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

    private func appRow(_ app: InstalledApp) -> some View {
        Button { onSelectApp(app) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.displayName?.isEmpty == false ? app.displayName! : app.bundleID).lineLimit(1)
                Text(app.bundleID).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedBundleID == app.bundleID ? .isSelected : [])
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selectedBundleID == app.bundleID ? Color.accentColor.opacity(0.2) : .clear,
                    in: RoundedRectangle(cornerRadius: 5))
    }

    static func inventoryLabel(_ observation: InstalledAppsObservation, device: DeviceSelection, now: Date) -> String {
        let current = observation.refreshed(at: now)
        guard device.lastObservation?.connectionState == .disconnected else { return current.label }
        switch current.freshness {
        case .current: return "Current inventory · connection last observed disconnected"
        case .stale: return "Last observed · stale · connection last observed disconnected"
        case .unknown: return "Unknown inventory · connection last observed disconnected"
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
