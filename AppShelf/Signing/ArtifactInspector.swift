import CryptoKit
import Foundation

struct SignedArtifactInspector: Sendable {
    var profileDecoder: ProfileDecoder

    func inspect(appURL: URL) async throws -> SignedArtifact {
        let app = appURL.standardizedFileURL
        let infoURL = app.appendingPathComponent("Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty else { throw ArtifactInspectionError.invalidBundle }

        let appProfile = try await profileDecoder.decode(profileURL: app.appendingPathComponent("embedded.mobileprovision"))
        guard isValid(appProfile, bundleID: bundleID, expectedTeam: appProfile.teamIdentifier) else {
            throw ArtifactInspectionError.invalidSigning
        }
        var expiries = [appProfile.expirationDate]
        let extensions = try extensionURLs(in: app)
        for ext in extensions {
            let extInfoURL = ext.appendingPathComponent("Info.plist")
            guard let extInfo = NSDictionary(contentsOf: extInfoURL) as? [String: Any],
                  let extBundleID = extInfo["CFBundleIdentifier"] as? String,
                  extBundleID.hasPrefix(bundleID + ".") else { throw ArtifactInspectionError.invalidSigning }
            let profile = try await profileDecoder.decode(profileURL: ext.appendingPathComponent("embedded.mobileprovision"))
            guard isValid(profile, bundleID: extBundleID, expectedTeam: appProfile.teamIdentifier) else {
                throw ArtifactInspectionError.invalidSigning
            }
            expiries.append(profile.expirationDate)
        }
        return SignedArtifact(appURL: app, bundleID: bundleID, sha256: try digest(of: app),
                              embeddedProfileExpiry: expiries.min())
    }

    private func isValid(_ profile: ProvisioningProfile, bundleID: String, expectedTeam: String) -> Bool {
        profile.teamIdentifier == expectedTeam &&
        profile.applicationIdentifier == "\(expectedTeam).\(bundleID)"
    }

    private func extensionURLs(in app: URL) throws -> [URL] {
        var extensions: [URL] = []
        try collectExtensions(in: app, fileManager: .default, into: &extensions)
        return extensions.sorted { $0.path < $1.path }
    }

    private func collectExtensions(in directory: URL, fileManager: FileManager, into extensions: inout [URL]) throws {
        for url in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []) {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if url.pathExtension == "appex", values.isSymbolicLink == true {
                throw ArtifactInspectionError.unreadableArtifact
            }
            guard values.isSymbolicLink != true else { continue }
            if url.pathExtension == "appex" { extensions.append(url) }
            if values.isDirectory == true {
                try collectExtensions(in: url, fileManager: fileManager, into: &extensions)
            }
        }
    }

    private func digest(of root: URL) throws -> String {
        var hasher = SHA256()
        let fm = FileManager.default
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        var entries: [(URL, Bool)] = []
        try collectEntries(in: canonicalRoot, fileManager: fm, bundleRoot: canonicalRoot, into: &entries)
        for (file, isSymbolicLink) in entries.sorted(by: { $0.0.path < $1.0.path }) {
            let relative = String(file.path.dropFirst(canonicalRoot.path.count + 1))
            let pathData = Data(relative.utf8)
            var length = UInt64(pathData.count).bigEndian
            withUnsafeBytes(of: &length) { hasher.update(data: Data($0)) }
            hasher.update(data: pathData)
            hasher.update(data: Data([isSymbolicLink ? 1 : 0]))
            if isSymbolicLink {
                let target = try fm.destinationOfSymbolicLink(atPath: file.path)
                let targetData = Data(target.utf8)
                length = UInt64(targetData.count).bigEndian
                withUnsafeBytes(of: &length) { hasher.update(data: Data($0)) }
                hasher.update(data: targetData)
                continue
            }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                length = UInt64(chunk.count).bigEndian
                withUnsafeBytes(of: &length) { hasher.update(data: Data($0)) }
                hasher.update(data: chunk)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func isContained(_ url: URL, in root: URL) -> Bool {
        url.path == root.path || url.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/")
    }

    private func collectEntries(in directory: URL, fileManager: FileManager, bundleRoot: URL, into entries: inout [(URL, Bool)]) throws {
        for url in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey], options: []) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                let target = try fileManager.destinationOfSymbolicLink(atPath: url.path)
                let resolvedTarget = URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent())
                    .standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
                // In-bundle links are hashed by their link target; their target entry is hashed separately.
                // Reject escaping and dangling links so external bytes cannot be omitted from artifact identity.
                guard isContained(resolvedTarget, in: bundleRoot), fileManager.fileExists(atPath: resolvedTarget.path) else {
                    throw ArtifactInspectionError.unreadableArtifact
                }
                entries.append((url, true))
            }
            else if values.isRegularFile == true { entries.append((url, false)) }
            else if values.isDirectory == true { try collectEntries(in: url, fileManager: fileManager, bundleRoot: bundleRoot, into: &entries) }
        }
    }
}

enum ArtifactInspectionError: Error {
    case invalidBundle
    case invalidSigning
    case unreadableArtifact
}
