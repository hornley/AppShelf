import SwiftUI

struct ProjectSettingsView: View {
    @ObservedObject var model: ProjectLibraryViewModel
    @State var project: TrustedProject

    var body: some View {
        Form {
            Text(project.bookmark.displayPath).textSelection(.enabled)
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
        .task {
            _ = await model.inspection(for: project)
            if let latest = model.project(id: project.id) { project = latest }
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
            if let s = model.inspections[project.id]?.schemes.first(where: { $0.scheme == project.buildSettings.scheme }) {
                project.buildSettings.configuration = s.configurations.first ?? "Debug"
                Task {
                    if let refreshed = await model.select(scheme: project.buildSettings.scheme, configuration: project.buildSettings.configuration, for: project) { project = refreshed }
                }
            }
        }
        .onChange(of: project.trustedForBuildScripts) { _, _ in
            Task { await model.update(project) }
        }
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
