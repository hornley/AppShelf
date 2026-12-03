import SwiftUI

@main
struct AppShelfApp: App {
    var body: some Scene {
        Window("AppShelf", id: "main") {
            RootView(container: AppContainer())
        }
        .defaultSize(width: 850, height: 620)
    }
}
