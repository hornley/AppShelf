import SwiftUI

struct ActivityView: View {
    let stage: OperationStage
    let message: String
    let result: OperationResult?
    let error: String?
    let onRevealLog: () -> Void
    let onDismissError: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if stage != .idle {
                HStack(spacing: 8) {
                    if stage == .building || stage == .installing || stage == .inspectingArtifact || stage == .verifyingInstallation || stage == .launching || stage == .validating {
                        ProgressView().controlSize(.small).accessibilityLabel("Operation in progress")
                    } else {
                        Image(systemName: stage == .completed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(stage == .completed ? .green : .orange)
                    }
                    Text(message.isEmpty ? stage.rawValue.capitalized : message)
                        .font(.callout).accessibilityAddTraits(.updatesFrequently)
                    Spacer()
                    if let path = result?.failureLogPath, !path.isEmpty {
                        Button("Show Log", systemImage: "doc.text.magnifyingglass", action: onRevealLog)
                    }
                }
            } else if let result {
                HStack(spacing: 8) {
                    Image(systemName: result.stage == .completed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(result.stage == .completed ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.message).font(.callout).lineLimit(2)
                        Text("Last operation · \(result.completedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if result.failureLogPath != nil {
                        Button("Show Log", systemImage: "doc.text.magnifyingglass", action: onRevealLog)
                    }
                }
            }
            if let error {
                HStack(alignment: .top) {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss", action: onDismissError).labelStyle(.iconOnly)
                        .accessibilityLabel("Dismiss error")
                }
            }
            if let provenance = result?.failureLogPath, !provenance.isEmpty {
                Button("Reveal diagnostic log", systemImage: "doc.text.magnifyingglass", action: onRevealLog)
                    .font(.caption)
            }
            Text("Expiry and install details describe AppShelf’s last verified installation. A same-ID app installed outside AppShelf may not be distinguishable.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .contain)
    }
}
