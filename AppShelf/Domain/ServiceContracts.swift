import Foundation

protocol LibraryStore: Sendable {
    func load() async throws -> LibrarySnapshot
    func save(_ snapshot: LibrarySnapshot) async throws
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot

    /// Persists only a successful device observation. Callers must not invoke
    /// this method when the device query fails.
    func recordInstalledApps(deviceID: String, apps: [DeviceApp], observedAt: Date) async throws -> LibrarySnapshot
    func markInstalledAppsStale(deviceID: String) async throws -> LibrarySnapshot
}

extension LibraryStore {
    func markInstalledAppsStale(deviceID: String) async throws -> LibrarySnapshot {
        try await update { snapshot in
            guard let existing = snapshot.installedAppsByDeviceID[deviceID] else { return }
            snapshot.installedAppsByDeviceID[deviceID] = InstalledAppsSnapshot(
                observedAt: existing.observedAt, apps: existing.apps, isStale: true)
        }
    }

    func recordInstalledApps(deviceID: String, apps: [DeviceApp], observedAt: Date = .now) async throws -> LibrarySnapshot {
        try await update { snapshot in
            snapshot.installedAppsByDeviceID[deviceID] = InstalledAppsSnapshot(
                observedAt: observedAt,
                apps: apps.map { InstalledApp(bundleID: $0.bundleID, displayName: $0.displayName,
                                               version: $0.version, metadata: $0.metadata) })
        }
    }
}

protocol ProjectInspector: Sendable {
    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection
}

protocol DeviceService: Sendable {
    func discoverPairedDevices() async throws -> [DeviceSelection]
    func listApps(deviceID: String) async throws -> [DeviceApp]
    func removeApp(bundleID: String, deviceID: String) async throws
    func install(appURL: URL, deviceID: String) async throws
    func launch(bundleID: String, deviceID: String) async throws
}

extension DeviceService {
    func removeApp(bundleID: String, deviceID: String) async throws {
        throw DeviceServiceContractError.removalUnavailable
    }
}

enum DeviceServiceContractError: Error, Sendable {
    case removalUnavailable
}

protocol ArtifactInspector: Sendable {
    func inspect(appURL: URL) async throws -> SignedArtifact
}

struct CommandRequest: Sendable {
    var executableURL: URL
    var arguments: [String]
    var workingDirectory: URL
}

struct CommandOutput: Sendable {
    var stdout: String
    var stderr: String
    var terminationStatus: Int32
}

protocol CommandRunning: Sendable {
    func run(_ request: CommandRequest) async throws -> CommandOutput
}

protocol AppBuilding: Sendable {
    func build(_ request: BuildRequest) async throws -> BuildOutput
}

protocol BuildInstalling: Sendable {
    func run(_ request: BuildRequest, device: DeviceSelection,
             progress: @escaping @Sendable (OperationStage, String) async -> Void) async throws -> OperationOutcome
    func cancel(operationID: UUID) async
}
