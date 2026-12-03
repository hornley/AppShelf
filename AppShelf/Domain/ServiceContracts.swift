import Foundation

protocol LibraryStore: Sendable {
    func load() async throws -> LibrarySnapshot
    func save(_ snapshot: LibrarySnapshot) async throws
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot
}

protocol ProjectInspector: Sendable {
    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection
}

protocol DeviceService: Sendable {
    func discoverPairedDevices() async throws -> [DeviceSelection]
    func listApps(deviceID: String) async throws -> [DeviceApp]
    func install(appURL: URL, deviceID: String) async throws
    func launch(bundleID: String, deviceID: String) async throws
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
