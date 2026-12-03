import SwiftUI

struct AddProjectView: View {
    @ObservedObject var model: ProjectLibraryViewModel

    var body: some View {
        Button("Add Project…", systemImage: "plus") {
            guard let url = ProjectBookmarkAccess.chooseProject() else { return }
            Task { await model.addProject(at: url) }
        }
    }
}
