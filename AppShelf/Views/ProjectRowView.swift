import SwiftUI

struct ProjectRowView: View {
    let project: TrustedProject
    let projectModel: ProjectLibraryViewModel
    let device: DeviceSelection?
    let lastOperation: OperationResult?
    let appObservation: InstalledAppsObservation?
    let isRunning: Bool
    let stage: OperationStage
    let stageMessage: String
    let canCancel: Bool
    let isBusy: Bool
    let onSettings: () -> Void
    let onLocate: () -> Void
    let onOpen: () -> Void
    let onBuild: () -> Void
    let onRenew: () -> Void
    let onCancel: () -> Void
    @State private var bundleIdentifier: String?

    private var isUnavailable: Bool {
        (try? ProjectBookmarkAccess.resolve(project.bookmark)) == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.headline)
                    Text(project.buildSettings.scheme.isEmpty ? "No app scheme selected" : "\(project.buildSettings.scheme) · \(project.buildSettings.configuration)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Project Details…", systemImage: "slider.horizontal.3", action: onSettings)
                    Button("Locate Project…", systemImage: "folder", action: onLocate)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuIndicator(.hidden)
                .accessibilityLabel("More actions for \(project.name)")
                .disabled(isBusy)
            }
            HStack(spacing: 18) {
                deviceSummary
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("INSTALLED STATUS").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    TimelineView(.periodic(from: .now, by: 10)) { timeline in
                        Text(installedStatus(at: timeline.date)).font(.callout)
                    }
                    if case .unknown(let nextStep, _) = projectModel.updateChecks[project.id] {
                        Text(nextStep).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Divider().frame(height: 28)
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    expirySummary(now: timeline.date)
                }
                Spacer(minLength: 4)
            }
            DisclosureGroup("Last AppShelf installation details") {
                provenanceDetails
                Text(provenanceMessage).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .font(.caption)
            .disabled(project.lastInstallation == nil)
            if isUnavailable {
                Label("Project location unavailable. Locate it to inspect settings and build.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text(stageMessage).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                if canCancel { Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction) }
                } else {
                    Button("Open", systemImage: "arrow.up.forward.app", action: onOpen)
                        .disabled(isBusy || device == nil || project.lastInstallation == nil || isUnavailable)
                        .help("Open the last AppShelf-installed app on the selected iPhone")
                    Button("Build & Install", systemImage: "hammer", action: onBuild)
                        .buttonStyle(.borderedProminent)
                        .disabled(isBusy || device == nil || isUnavailable || project.buildSettings.scheme.isEmpty)
                    Button("Renew & Install", systemImage: "arrow.clockwise", action: onRenew)
                        .disabled(isBusy || device == nil || isUnavailable || project.buildSettings.scheme.isEmpty || project.lastInstallation == nil)
                        .help("Build and install this project's app in place, then compare signing expiry")
                }
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .task(id: bundleIdentityRequestID) {
            let inspectedIdentifier = await projectModel.bundleIdentifier(for: project)
            guard !Task.isCancelled else { return }
            bundleIdentifier = inspectedIdentifier
        }
    }

    @ViewBuilder private var deviceSummary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("SELECTED IPHONE").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            if let device {
                Label(device.name, systemImage: "iphone.gen3")
                    .font(.callout)
                if let observation = device.lastObservation {
                    Text("\(observation.connectionState == .connected ? "Connected" : "Last seen offline") · \(observation.observedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Choose a device above").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func expirySummary(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("RECORDED SIGNING EXPIRY").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            if let provenance = project.lastInstallation,
               case .lastAppShelfInstallation = provenanceState,
               let expiry = provenance.embeddedProfileExpiry {
                let remaining = expiry.timeIntervalSince(now)
                Label(remaining <= 0 ? "Expired" : countdown(remaining), systemImage: remaining <= 0 ? "clock.badge.exclamationmark" : "clock")
                    .font(.callout.weight(.medium)).foregroundStyle(remaining <= 0 ? .red : .primary)
                Text("Expires \(expiry.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            } else if project.lastInstallation != nil {
                Text("Unknown").font(.callout).foregroundStyle(.secondary)
                Text(provenanceMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Text("Unknown").font(.callout).foregroundStyle(.secondary)
                Text("No AppShelf install record").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var provenanceDetails: some View {
        if let record = project.lastInstallation {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow { Text("Bundle ID").foregroundStyle(.secondary); Text(record.bundleID).textSelection(.enabled) }
                GridRow { Text("Installed on device").foregroundStyle(.secondary); Text(record.deviceID).textSelection(.enabled) }
                GridRow { Text("Artifact SHA-256").foregroundStyle(.secondary); Text(record.artifactSHA256).textSelection(.enabled).font(.system(.caption, design: .monospaced)) }
                GridRow { Text("Recorded profile expiry").foregroundStyle(.secondary); Text(record.embeddedProfileExpiry?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown") }
                GridRow { Text("Installed").foregroundStyle(.secondary); Text(record.installedAt.formatted(date: .abbreviated, time: .shortened)) }
                GridRow { Text("Device observed").foregroundStyle(.secondary); Text(record.lastObservedAt.formatted(date: .abbreviated, time: .shortened)) }
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
        }
    }

    private var provenanceState: ProvenanceState {
        ProvenancePolicy.state(record: project.lastInstallation, selectedDeviceID: device?.id,
                               observedDeviceID: appObservation?.deviceID,
                               observationIsCurrent: appObservation?.refreshed(at: .now).isCurrent == true)
    }

    private var bundleIdentityRequestID: String {
        "\(project.id.uuidString)|\(project.buildSettings.scheme)|\(project.buildSettings.configuration)|\(project.bookmark.displayPath)|\(String(describing: projectModel.updateChecks[project.id]))"
    }

    private func installedStatus(at now: Date) -> String {
        let identifier: String?
        if let state = projectModel.updateChecks[project.id] {
            identifier = state.bundleIdentifier
        } else {
            identifier = bundleIdentifier
        }
        switch appObservation?.status(for: identifier, selectedDeviceID: device?.id, now: now) ?? .unknown {
        case .installedObserved: return "Installed (observed)"
        case .absentObserved: return "Not installed (observed)"
        case .lastObservedInstalled: return "Last observed installed"
        case .lastObservedAbsent: return "Last observed absent"
        case .unknown: return "Installed status unknown"
        }
    }

    private var provenanceMessage: String {
        switch provenanceState {
        case .none: return "No install record"
        case .lastAppShelfInstallation(_, let caveat): return caveat
        case .uncertain(let reason): return reason
        }
    }

    private func countdown(_ interval: TimeInterval) -> String {
        if interval < 24 * 60 * 60 {
            let minutes = max(0, Int(interval / 60))
            let hours = minutes / 60
            return hours > 0 ? "\(hours)h \(minutes % 60)m left" : "\(minutes)m left"
        }
        return "\(Int(interval / 86_400)) days left"
    }
}
