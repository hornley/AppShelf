import Foundation

struct ProvisioningProfile: Sendable {
    var expirationDate: Date
    var teamIdentifier: String
    var applicationIdentifier: String
}

struct ProfileDecoder: Sendable {
    var commandRunner: any CommandRunning

    func decode(profileURL: URL) async throws -> ProvisioningProfile {
        let output = try await commandRunner.run(CommandRequest(
            executableURL: URL(fileURLWithPath: "/usr/bin/security"),
            arguments: ["cms", "-D", "-i", profileURL.path],
            workingDirectory: profileURL.deletingLastPathComponent()))
        guard output.terminationStatus == 0 else { throw ProfileDecodeError.commandFailed(output.stderr) }
        guard let data = output.stdout.data(using: .utf8) else { throw ProfileDecodeError.invalidProfile }
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let expiry = plist["ExpirationDate"] as? Date,
              let team = (plist["TeamIdentifier"] as? [String])?.first,
              let entitlements = plist["Entitlements"] as? [String: Any],
              let appIdentifier = entitlements["application-identifier"] as? String else {
            throw ProfileDecodeError.invalidProfile
        }
        return ProvisioningProfile(expirationDate: expiry, teamIdentifier: team,
                                   applicationIdentifier: appIdentifier)
    }
}

enum ProfileDecodeError: Error {
    case invalidProfile
    case commandFailed(String)
}
