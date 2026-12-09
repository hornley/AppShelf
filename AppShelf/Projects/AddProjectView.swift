import SwiftUI

struct AddProjectView: View {
    @ObservedObject var model: ProjectLibraryViewModel
    let failureLogPath: String?
    let onShowFailureDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("Add Project…", systemImage: "plus") {
                    guard !model.isAddingProject,
                          let url = ProjectBookmarkAccess.chooseProject() else { return }
                    Task { await model.addProject(at: url) }
                }
                .disabled(model.isAddingProject)
                if let status = model.addStatus {
                    statusView(status)
                }
            }
        }
    }

    @ViewBuilder
    private func statusView(_ status: ProjectAddStatus) -> some View {
        switch status {
        case .adding:
            ProgressView("Adding project…")
                .controlSize(.small)
                .accessibilityLabel("Adding project")
        case .added(let name):
            Label("Added \(name)", systemImage: "checkmark.circle.fill")
                .lineLimit(1)
                .foregroundStyle(.green)
                .accessibilityElement(children: .combine)
        case .alreadyPresent(let name):
            Label("\(name) is already in Projects", systemImage: "checkmark.circle")
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
        case .failed(let message):
            HStack(spacing: 4) {
                Text(message).lineLimit(1).foregroundStyle(.red)
                if failureLogPath != nil {
                    Button("Show Details", action: onShowFailureDetails)
                        .buttonStyle(.link)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}
