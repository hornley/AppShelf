import SwiftUI

struct RootView: View {
    @StateObject private var container: AppContainer

    init(container: AppContainer) { _container = StateObject(wrappedValue: container) }

    var body: some View {
        LibraryView(container: container)
            .task { await container.load() }
            .frame(minWidth: 760, minHeight: 520)
    }
}
