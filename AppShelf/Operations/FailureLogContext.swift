import Foundation

enum FailureOperationKind: String, Sendable {
    case buildAndInstall
    case renewAndInstall
    case projectUpdateCheck
    case deviceDiscovery
    case installedAppsRefresh
    case recoveryRemoval
    case recoveryVerification
    case open
}

enum FailureErrorCategory: String, Sendable {
    case projectTrust
    case projectUnavailable
    case projectInspection
    case deviceUnavailable
    case deviceLocked
    case deviceDiscovery
    case build
    case signing
    case install
    case launch
    case identity
    case xcodeUnavailable
    case persistence
    case inventory
    case removal
    case freeAccountAppLimit
    case operationFailure
}

struct FailureDeviceContext: Sendable {
    var name: String
    var identifier: String
}

/// Fixed labels only; process arguments and their values never enter this type.
enum FailureCommandSummary: String, Sendable {
    case unavailable = "unavailable"
    case xcodebuild = "xcodebuild"
    case devicectlDeviceInfoApps = "xcrun devicectl device info apps"
    case devicectlDeviceInstallApp = "xcrun devicectl device install app"
    case devicectlDeviceProcessLaunch = "xcrun devicectl device process launch"
    case devicectlDeviceUninstallApp = "xcrun devicectl device uninstall app"
    case devicectlListDevices = "xcrun devicectl list devices"
}

struct FailureLogContext: Sendable {
    var operationKind: FailureOperationKind
    var category: FailureErrorCategory
    var device: FailureDeviceContext?
    var commandSummary: FailureCommandSummary?
    var timestamp: Date
    var sensitivePaths: [String]

    init(operationKind: FailureOperationKind, category: FailureErrorCategory,
         device: FailureDeviceContext? = nil,
         commandSummary: FailureCommandSummary? = nil,
         timestamp: Date = Date(), sensitivePaths: [String] = []) {
        self.operationKind = operationKind
        self.category = category
        self.device = device
        self.commandSummary = commandSummary
        self.timestamp = timestamp
        self.sensitivePaths = sensitivePaths
    }
}
