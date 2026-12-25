import Foundation

enum OperationKind: Equatable, Sendable {
    case buildAndInstall
    case renewAndInstall
    case launch
}

enum OperationFailureCategory: Equatable, Sendable {
    case projectTrust
    case projectUnavailable
    case deviceUnavailable
    case deviceLocked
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
}

enum OperationError: LocalizedError {
    case projectNotTrusted
    case projectUnavailable
    case deviceUnavailable
    case deviceLocked
    case buildFailed(String)
    case artifactMismatch
    case installFailed(String)
    case identityMismatch
    case launchFailed(String)
    case xcodeUnavailable
    case signingFailed(String)
    case persistenceFailed(String)
    case inventoryFailed(String)
    case removalFailed(String)
    case processFailure(category: OperationFailureCategory, logCategory: FailureErrorCategory,
                        diagnostic: String, output: CommandOutput?, summary: FailureCommandSummary,
                        sensitivePaths: [String] = [])

    var category: OperationFailureCategory {
        switch self {
        case .projectNotTrusted: .projectTrust
        case .projectUnavailable: .projectUnavailable
        case .deviceUnavailable: .deviceUnavailable
        case .deviceLocked: .deviceLocked
        case .buildFailed(let detail): Self.isAppleFreeAccountAppLimit(detail) ? .freeAccountAppLimit : .build
        case .artifactMismatch: .identity
        case .installFailed(let detail): Self.isAppleFreeAccountAppLimit(detail) ? .freeAccountAppLimit : .install
        case .identityMismatch: .identity
        case .launchFailed: .launch
        case .xcodeUnavailable: .xcodeUnavailable
        case .signingFailed(let detail): Self.isAppleFreeAccountAppLimit(detail) ? .freeAccountAppLimit : .signing
        case .persistenceFailed: .persistence
        case .inventoryFailed: .inventory
        case .removalFailed: .removal
        case .processFailure(let category, _, let diagnostic, _, _, _):
            Self.isAppleFreeAccountAppLimit(diagnostic) && [.build, .signing, .install].contains(category)
                ? .freeAccountAppLimit : category
        }
    }

    var failureLogCategory: FailureErrorCategory {
        if case .processFailure(let category, let logCategory, let diagnostic, _, _, _) = self {
            return Self.isAppleFreeAccountAppLimit(diagnostic) && [.build, .signing, .install].contains(category)
                ? .freeAccountAppLimit : logCategory
        }
        return switch category {
        case .projectTrust: .projectTrust
        case .projectUnavailable: .projectUnavailable
        case .deviceUnavailable: .deviceUnavailable
        case .deviceLocked: .deviceLocked
        case .build: .build
        case .signing: .signing
        case .install: .install
        case .launch: .launch
        case .identity: .identity
        case .xcodeUnavailable: .xcodeUnavailable
        case .persistence: .persistence
        case .inventory: .inventory
        case .removal: .removal
        case .freeAccountAppLimit: .freeAccountAppLimit
        }
    }

    /// Only an explicit Apple free-account app-limit result during an installation
    /// operation may begin the installed-app recovery flow.
    func canStartInstalledAppRecovery(for operation: OperationKind) -> Bool {
        category == .freeAccountAppLimit && (operation == .buildAndInstall || operation == .renewAndInstall)
    }

    var userMessage: String {
        switch category {
        case .projectTrust: "This project is not trusted for building."
        case .projectUnavailable: "The project could not be opened."
        case .deviceUnavailable: "The selected iPhone is unavailable."
        case .deviceLocked: "The iPhone is locked."
        case .build: "Xcode could not build the app."
        case .signing: "The app could not be signed for this iPhone."
        case .install: "The app could not be installed."
        case .launch: "The app installed but could not be opened."
        case .identity: "AppShelf could not verify the installed app."
        case .xcodeUnavailable: "Xcode command line tools are unavailable."
        case .persistence: "AppShelf could not save this change."
        case .inventory: "AppShelf could not read the iPhone’s installed apps."
        case .removal: "AppShelf could not remove the selected app."
        case .freeAccountAppLimit: "Apple’s free-account app limit blocked installation."
        }
    }

    var nextStep: String {
        switch category {
        case .projectTrust: "Review the project and trust it before building."
        case .projectUnavailable: "Reconnect the project folder and try again."
        case .deviceUnavailable: "Unlock and reconnect the iPhone, then refresh the device list."
        case .deviceLocked: "Unlock the iPhone and try again."
        case .build: "Review the build log and the project’s build settings."
        case .signing: "Review the project’s signing settings in Xcode."
        case .install: "Reconnect and unlock the iPhone, then try again. No app was removed."
        case .launch: "Check the app’s launch requirements and the iPhone’s state."
        case .identity: "Check the selected scheme and app bundle identifier."
        case .xcodeUnavailable: "Select an installed Xcode with xcode-select, then try again."
        case .persistence: "Check that AppShelf can write to its local data folder, then try again."
        case .inventory: "Reconnect the iPhone and refresh its installed-app list."
        case .removal: "Refresh the installed-app list and review the selected app."
        case .freeAccountAppLimit: "Review the iPhone’s installed apps to continue. AppShelf will remove nothing without your confirmation."
        }
    }

    var errorDescription: String? { "\(userMessage) \(nextStep)" }

    /// Raw failure detail for the local diagnostic log. Keep it out of alert text.
    var diagnostic: String? {
        let value: String
        switch self {
        case .buildFailed(let detail), .installFailed(let detail), .launchFailed(let detail),
             .signingFailed(let detail), .persistenceFailed(let detail), .inventoryFailed(let detail),
             .removalFailed(let detail): value = detail
        case .processFailure(_, _, let detail, _, _, _): value = detail
        default: return nil
        }
        return value.isEmpty ? nil : value
    }

    var failureCommandOutput: CommandOutput? {
        if case .processFailure(_, _, _, let output, _, _) = self { return output }
        return nil
    }

    var failureCommandSummary: FailureCommandSummary? {
        if case .processFailure(_, _, _, _, let summary, _) = self { return summary }
        return nil
    }

    var failureSensitivePaths: [String] {
        if case .processFailure(_, _, _, _, _, let paths) = self { return paths }
        return []
    }

    private static func isAppleFreeAccountAppLimit(_ detail: String) -> Bool {
        let text = detail.lowercased()
        // Match Apple’s explicit free provisioning app-count result only. Broad
        // signing or provisioning failures must remain ordinary failures.
        return text.contains("maximum number of apps for free development") ||
            text.contains("maximum number of apps installed using a free provisioning profile") ||
            text.contains("maximum number of apps using a free developer profile") ||
            text.contains("this device has reached the maximum number of installed apps using a free developer profile")
    }
}
