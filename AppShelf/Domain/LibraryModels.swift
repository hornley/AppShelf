import Foundation

enum ProjectKind: String, Codable, Sendable {
    case xcodeProject
    case xcodeWorkspace
}

struct ProjectBookmark: Codable, Sendable {
    var data: Data
    var displayPath: String
    var isStale: Bool
}

struct ProjectBuildSettings: Codable, Sendable {
    var scheme: String
    var configuration: String
    var developmentTeam: String?
}

struct SchemeInspection: Codable, Sendable {
    var scheme: String
    var configurations: [String]
    var developmentTeam: String?
}

struct TrustedProject: Codable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var kind: ProjectKind
    var bookmark: ProjectBookmark
    var buildSettings: ProjectBuildSettings
    var trustedForBuildScripts: Bool
    var lastInstallation: InstallationProvenance?

    init(id: UUID = UUID(), name: String, kind: ProjectKind, bookmark: ProjectBookmark,
         buildSettings: ProjectBuildSettings, trustedForBuildScripts: Bool = false,
         lastInstallation: InstallationProvenance? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.bookmark = bookmark
        self.buildSettings = buildSettings
        self.trustedForBuildScripts = trustedForBuildScripts
        self.lastInstallation = lastInstallation
    }
}

struct DeviceObservation: Codable, Sendable {
    var observedAt: Date
    var connectionState: DeviceConnectionState
    var transport: String?
}

enum DeviceConnectionState: String, Codable, Sendable {
    case connected
    case disconnected
    case unavailable
}

struct DeviceSelection: Codable, Identifiable, Sendable {
    var id: String
    var name: String
    var platform: String
    var pairingState: String
    var lastObservation: DeviceObservation?
}

struct InstallationProvenance: Codable, Sendable {
    var deviceID: String
    var bundleID: String
    var artifactSHA256: String
    var embeddedProfileExpiry: Date?
    var installedAt: Date
    var lastObservedAt: Date
}

enum OperationStage: String, Codable, Sendable {
    case idle
    case validating
    case building
    case inspectingArtifact
    case installing
    case verifyingInstallation
    case launching
    case completed
    case cancelled
    case failed
}

struct OperationResult: Codable, Sendable {
    var operationID: UUID
    var stage: OperationStage
    var message: String
    var completedAt: Date
    var failureLogPath: String?
}

struct LibrarySnapshot: Codable, Sendable {
    static let currentSchemaVersion = 1
    var schemaVersion: Int
    var projects: [TrustedProject]
    var selectedDevice: DeviceSelection?
    var lastOperation: OperationResult?

    init(schemaVersion: Int = LibrarySnapshot.currentSchemaVersion,
         projects: [TrustedProject] = [], selectedDevice: DeviceSelection? = nil,
         lastOperation: OperationResult? = nil) {
        self.schemaVersion = schemaVersion
        self.projects = projects
        self.selectedDevice = selectedDevice
        self.lastOperation = lastOperation
    }
}

struct ProjectInspection: Sendable {
    var schemes: [SchemeInspection]
}

struct DeviceApp: Sendable {
    var bundleID: String
    var version: String?
}

struct SignedArtifact: Sendable {
    var appURL: URL
    var bundleID: String
    var sha256: String
    var embeddedProfileExpiry: Date?
}

struct BuildRequest: Sendable {
    var operationID: UUID
    var project: TrustedProject
    var projectURL: URL
    var derivedDataURL: URL
    var destinationDeviceID: String

    init(operationID: UUID = UUID(), project: TrustedProject, projectURL: URL,
         derivedDataURL: URL, destinationDeviceID: String) {
        self.operationID = operationID
        self.project = project
        self.projectURL = projectURL
        self.derivedDataURL = derivedDataURL
        self.destinationDeviceID = destinationDeviceID
    }
}

struct BuildOutput: Sendable {
    var appURL: URL
    var stdout: String
    var stderr: String
}

struct OperationOutcome: Sendable {
    var operationID: UUID
    var result: OperationResult
    var provenance: InstallationProvenance?
}
