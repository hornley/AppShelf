import SwiftUI
import AppKit

struct ProjectUpdateDiagnosticLogReference: Equatable {
    let path: String
    let request: ProjectUpdateCheckRequest

    func visiblePath(for currentRequest: ProjectUpdateCheckRequest?) -> String? {
        guard currentRequest == request else { return nil }
        return path
    }
}

struct ProjectSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: ProjectLibraryViewModel
    @State var project: TrustedProject
    @State private var showingUpdateFailure = false
    @State private var updateFailureLog: ProjectUpdateDiagnosticLogReference?
    @State private var presentationGeneration = UUID()
    @State private var active = true
    @State private var pendingTask: Task<Void, Never>?
    var saveDiagnostic: (String, CommandOutput?, String?) async -> String? = { _, _, _ in nil }

    var body: some View {
        Form {
            Text(project.bookmark.displayPath).textSelection(.enabled)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Check for Updates", systemImage: "arrow.clockwise") {
                        Task { await checkForUpdatesManually() }
                    }
                    .disabled(isCheckingUpdates)
                    if isCheckingUpdates { ProgressView().controlSize(.small) }
                }
                if let checkState = model.updateChecks[project.id], case .updated(let bundleID) = checkState {
                    Label("Identity refreshed: \(bundleID)", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                } else if let checkState = model.updateChecks[project.id], case .unknown(let nextStep, let detail) = checkState {
                    Label("Project identity is unknown", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                    Text(nextStep).font(.caption).foregroundStyle(.secondary)
                    if let detail, !detail.isEmpty {
                        Button("Show Details") {
                            revealCurrentLogIfAvailable()
                        }
                        .disabled(currentFailureLogPath == nil)
                            .font(.caption)
                    }
                }
            }
            if let inspection = model.inspections[project.id], inspection.schemes.count > 0 {
                Picker("Scheme", selection: $project.buildSettings.scheme) {
                    ForEach(inspection.schemes, id: \.scheme) { Text($0.scheme).tag($0.scheme) }
                }
                if let selected = inspection.schemes.first(where: { $0.scheme == project.buildSettings.scheme }) {
                    Picker("Configuration", selection: configurationBinding) {
                        ForEach(selected.configurations, id: \.self) { Text($0).tag($0) }
                    }
                    if let team = project.buildSettings.developmentTeam {
                        LabeledContent("Project Team", value: team)
                    }
                }
            } else {
                Text("Scheme selection is unavailable. Refresh the project inspection.")
            }
            Toggle("I trust this project’s build scripts to run", isOn: $project.trustedForBuildScripts)
                .help("Xcode build phases and scripts can execute code on this Mac.")
        }
        .padding()
        .frame(minWidth: 460)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding()
            .background(.regularMaterial)
        }
        .alert("Project update check failed", isPresented: $showingUpdateFailure) {
            if currentFailureLogPath != nil {
                Button("Show Details") { revealCurrentLogIfAvailable() }
            }
            Button("Dismiss", role: .cancel) { }
        } message: {
            Text("AppShelf could not confirm this project’s selected iOS app identity.\n\nNext step: \(updateFailureNextStep)")
        }
        .task {
            _ = await model.inspection(for: project)
            if let latest = model.project(id: project.id) { project = latest }
        }
        .onAppear { active = true }
        .onDisappear {
            active = false
            presentationGeneration = UUID()
            pendingTask?.cancel()
            pendingTask = nil
            showingUpdateFailure = false
        }
        .toolbar {
            Button("Locate…") {
                guard let url = ProjectBookmarkAccess.chooseProject() else { return }
                Task {
                    if let refreshed = await model.locate(project, at: url) { project = refreshed }
                }
            }
        }
        .onChange(of: project.buildSettings.scheme) { _, _ in
            invalidateStaleDiagnosticLog()
            if let s = model.inspections[project.id]?.schemes.first(where: { $0.scheme == project.buildSettings.scheme }) {
                project.buildSettings.configuration = s.configurations.first ?? "Debug"
                Task {
                    if let refreshed = await model.select(scheme: project.buildSettings.scheme, configuration: project.buildSettings.configuration, for: project) { project = refreshed }
                }
            }
        }
        .onChange(of: project.buildSettings.configuration) { _, _ in
            invalidateStaleDiagnosticLog()
        }
        .onChange(of: model.updateChecks[project.id]) { _, _ in
            invalidateStaleDiagnosticLog()
        }
        .onChange(of: project.trustedForBuildScripts) { _, _ in
            Task { await model.update(project) }
        }
    }

    private var isCheckingUpdates: Bool {
        if let state = model.updateChecks[project.id], case .checking = state { return true }
        return false
    }

    private var currentFailureLogPath: String? {
        guard let updateFailureLog,
              model.isCurrent(updateFailureLog.request),
              updateFailureLog.request == model.currentUpdateRequest(for: project) else { return nil }
        return updateFailureLog.path
    }

    private var updateFailureNextStep: String {
        guard let state = model.updateChecks[project.id], case .unknown(let nextStep, _) = state else {
            return "Open Project Details, correct the selected scheme and configuration, or locate the project again."
        }
        return nextStep
    }

    private func checkForUpdatesManually() async {
        updateFailureLog = nil
        showingUpdateFailure = false
        let lifecycle = presentationGeneration
        let outcome = await model.checkForUpdates(project)
        guard active, lifecycle == presentationGeneration, model.isCurrent(outcome.request), !Task.isCancelled else { return }
        guard let state = outcome.state, case .unknown(_, let detail) = state, let detail else { return }
        await presentFailure(detail, output: outcome.failureOutput, projectPath: outcome.failureProjectPath,
                             request: outcome.request, lifecycle: lifecycle)
    }

    private func presentFailure(_ detail: String, output: CommandOutput?, projectPath: String?, request: ProjectUpdateCheckRequest?, lifecycle: UUID) async {
        guard active, lifecycle == presentationGeneration, let request, model.isCurrent(request) else { return }
        let path = await saveDiagnostic(detail, output, projectPath)
        guard active, lifecycle == presentationGeneration, model.isCurrent(request), !Task.isCancelled else { return }
        updateFailureLog = path.map { ProjectUpdateDiagnosticLogReference(path: $0, request: request) }
        showingUpdateFailure = true
    }

    private func invalidateStaleDiagnosticLog() {
        guard updateFailureLog != nil else { return }
        guard currentFailureLogPath != nil else {
            self.updateFailureLog = nil
            showingUpdateFailure = false
            return
        }
    }

    private func revealCurrentLogIfAvailable() {
        guard let path = currentFailureLogPath else { return }
        revealLog(path: path)
    }

    private func revealLog(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private var configurationBinding: Binding<String> {
        Binding(get: { project.buildSettings.configuration }, set: { value in
            project.buildSettings.configuration = value
            Task {
                if let refreshed = await model.select(scheme: project.buildSettings.scheme, configuration: value, for: project) { project = refreshed }
            }
        })
    }
}
