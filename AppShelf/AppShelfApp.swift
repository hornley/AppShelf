import SwiftUI

enum AppLaunchMode: Equatable {
    case normal
    case testHost

    static func resolve(environment: [String: String]) -> Self {
        environment.keys.contains { $0.hasPrefix("XCTest") } ? .testHost : .normal
    }
}

@main
struct AppShelfEntry {
    static let launchMode = AppLaunchMode.resolve(environment: ProcessInfo.processInfo.environment)

    static func main() {
        switch launchMode {
        case .normal: AppShelfApp.main()
        case .testHost: AppShelfTestHost.main()
        }
    }
}

struct AppShelfTestHost: App {
    var body: some Scene {
        Settings { EmptyView() }
    }
}

struct AppShelfApp: App {
    var body: some Scene {
        Window("AppShelf", id: "main") {
            RootView(container: AppContainer())
        }
        .defaultSize(width: 850, height: 620)
    }
}
