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
    var bundleIdentifier: String? = nil
    var bundleIdentifiersByConfiguration: [String: String] = [:]

    func bundleIdentifier(for configuration: String) -> String? {
        if !bundleIdentifiersByConfiguration.isEmpty {
            return bundleIdentifiersByConfiguration[configuration]
        }
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
        return bundleIdentifier
    }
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
    var isLocked: Bool? = nil
}

enum DeviceConnectionState: String, Codable, Sendable {
    case connected
    case disconnected
    case unavailable

    var allowsDeviceOperations: Bool { self != .unavailable }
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
    var inventoryRefreshFailure: String? = nil
    var projectID: UUID? = nil
}

struct InstalledApp: Codable, Sendable, Equatable {
    var bundleID: String
    var displayName: String?
    var version: String?
    var metadata: [String: String]?
}

/// The latest successful observation for one device. Device identity is the
/// dictionary key in `LibrarySnapshot`, so names that can change are not stored here.
struct InstalledAppsSnapshot: Codable, Sendable, Equatable {
    var observedAt: Date
    var apps: [InstalledApp]
    var isStale: Bool

    init(observedAt: Date, apps: [InstalledApp], isStale: Bool = false) {
        self.observedAt = observedAt
        self.apps = apps
        self.isStale = isStale
    }

    private enum CodingKeys: String, CodingKey { case observedAt, apps, isStale }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        observedAt = try values.decode(Date.self, forKey: .observedAt)
        apps = try values.decode([InstalledApp].self, forKey: .apps)
        isStale = try values.decodeIfPresent(Bool.self, forKey: .isStale) ?? false
    }
}

enum InstalledAppsFreshness: Equatable, Sendable {
    case current
    case stale
    case unknown
}

enum InstalledAppsPolicy {
    static let currentWindow: TimeInterval = 120

    static func freshness(of snapshot: InstalledAppsSnapshot?, now: Date = .now) -> InstalledAppsFreshness {
        guard let snapshot else { return .unknown }
        let age = now.timeIntervalSince(snapshot.observedAt)
        guard age >= 0 else { return .unknown }
        guard !snapshot.isStale else { return .stale }
        return age < currentWindow ? .current : .stale
    }
}

struct LibrarySnapshot: Codable, Sendable {
    static let currentSchemaVersion = 2
    var schemaVersion: Int
    var projects: [TrustedProject]
    var selectedDevice: DeviceSelection?
    var lastOperation: OperationResult?
    var installedAppsByDeviceID: [String: InstalledAppsSnapshot]

    init(schemaVersion: Int = LibrarySnapshot.currentSchemaVersion,
         projects: [TrustedProject] = [], selectedDevice: DeviceSelection? = nil,
         lastOperation: OperationResult? = nil,
         installedAppsByDeviceID: [String: InstalledAppsSnapshot] = [:]) {
        self.schemaVersion = schemaVersion
        self.projects = projects
        self.selectedDevice = selectedDevice
        self.lastOperation = lastOperation
        self.installedAppsByDeviceID = installedAppsByDeviceID
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, projects, selectedDevice, lastOperation, installedAppsByDeviceID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        projects = try container.decode([TrustedProject].self, forKey: .projects)
        selectedDevice = try container.decodeIfPresent(DeviceSelection.self, forKey: .selectedDevice)
        lastOperation = try container.decodeIfPresent(OperationResult.self, forKey: .lastOperation)
        if schemaVersion == 1 {
            installedAppsByDeviceID = try container.decodeIfPresent([String: InstalledAppsSnapshot].self,
                                                                     forKey: .installedAppsByDeviceID) ?? [:]
        } else {
            installedAppsByDeviceID = try container.decode([String: InstalledAppsSnapshot].self,
                                                            forKey: .installedAppsByDeviceID)
        }
    }
}

struct ProjectInspection: Sendable {
    var schemes: [SchemeInspection]
}

struct DeviceApp: Sendable {
    var bundleID: String
    var displayName: String?
    var version: String?
    var metadata: [String: String]?

    init(bundleID: String, displayName: String? = nil, version: String? = nil, metadata: [String: String]? = nil) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.version = version
        self.metadata = metadata
    }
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
