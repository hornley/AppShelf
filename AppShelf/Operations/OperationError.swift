import Foundation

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

    var errorDescription: String? {
        switch self {
        case .projectNotTrusted: "Trust this project before building; its Xcode build scripts can run."
        case .projectUnavailable: "The project location is unavailable. Locate the project and try again."
        case .deviceUnavailable: "The selected iPhone is disconnected or unavailable. Reconnect and refresh the device list."
        case .deviceLocked: "Unlock the iPhone, keep it connected, and try again."
        case .buildFailed(let detail): Self.guidance(detail, fallback: "Review the build log and project signing settings.")
        case .artifactMismatch: "The built app does not match the selected project's bundle identity. Check the scheme and build settings."
        case .installFailed(let detail): Self.guidance(detail, fallback: "Unlock and reconnect the iPhone, then retry. No app was removed.")
        case .identityMismatch: "The installed app identity could not be verified. Check the device and bundle ID; provenance was not saved."
        case .launchFailed(let detail): Self.guidance(detail, fallback: "Check the app's launch requirements and device state, then retry. No app was removed.")
        case .xcodeUnavailable: "Xcode command line tools are unavailable. Select the installed Xcode in xcode-select and retry."
        case .signingFailed(let detail): "The built artifact's signing data is invalid or unreadable. Check the project's signing settings. \(detail)"
        }
    }

    private static func guidance(_ detail: String, fallback: String) -> String {
        let lower = detail.lowercased()
        if lower.contains("maximum number") || lower.contains("app limit") || lower.contains("free provisioning") {
            return "Apple's free-account app limit blocked installation. Keep all installed apps; remove nothing. \(detail)"
        }
        if lower.contains("locked") { return "Unlock the iPhone and retry. \(detail)" }
        if lower.contains("not found") || lower.contains("no such file") { return "Select the active Xcode installation and retry. \(detail)" }
        return "\(fallback) \(detail)"
    }
}
