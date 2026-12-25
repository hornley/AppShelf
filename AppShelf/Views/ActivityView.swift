import SwiftUI

struct ActivityView: View {
    let stage: OperationStage
    let message: String
    let result: OperationResult?
    let activeOperationID: UUID?
    let error: String?
    let onRevealLog: () -> Void
    let onDismissError: () -> Void
    let onReviewInstalledApps: () -> Void
    let canReviewInstalledApps: Bool
    let recoveryBusy: Bool
    let recoveryBusyMessage: String
    let recoveryCancellationPending: Bool
    let onCancelRecovery: () -> Void

    var body: some View {
        let matching = activeOperationID == nil || result?.operationID == activeOperationID ? result : nil
        let visibleResult = matching.map { RetryResultFinalization.isPending($0, operationID: $0.operationID) && activeOperationID == nil ? RetryResultFinalization.interrupted($0) : $0 }
        VStack(alignment: .leading, spacing: 8) {
            if recoveryBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityLabel("Installed app recovery in progress")
                    Text(recoveryBusyMessage).font(.callout).accessibilityAddTraits(.updatesFrequently)
                    Spacer()
                    Button("Cancel Recovery", action: onCancelRecovery)
                        .keyboardShortcut(.cancelAction)
                        .disabled(recoveryCancellationPending)
                }
            } else if stage != .idle {
                HStack(spacing: 8) {
                    if [.building, .installing, .inspectingArtifact, .verifyingInstallation, .launching, .validating].contains(stage) {
                        ProgressView().controlSize(.small).accessibilityLabel("Operation in progress")
                    } else {
                        Image(systemName: stage == .completed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(stage == .completed ? .green : .orange)
                    }
                    Text(message.isEmpty ? stage.rawValue.capitalized : message).font(.callout).accessibilityAddTraits(.updatesFrequently)
                    Spacer()
                    if visibleResult?.failureLogPath != nil { Button("Show Details", systemImage: "doc.text.magnifyingglass", action: onRevealLog) }
                }
            } else if let result = visibleResult {
                HStack(spacing: 8) {
                    Image(systemName: result.stage == .completed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(result.stage == .completed ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.message).font(.callout).lineLimit(2)
                        Text("Last operation · \(result.completedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if result.failureLogPath != nil { Button("Show Details", systemImage: "doc.text.magnifyingglass", action: onRevealLog) }
                }
            }
            if canReviewInstalledApps { Button("Review Installed Apps", systemImage: "square.grid.2x2", action: onReviewInstalledApps) }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
            Text("Expiry and install details describe AppShelf’s last completed installation. Inventory is a separate observation.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
        .accessibilityElement(children: .contain)
    }
}
