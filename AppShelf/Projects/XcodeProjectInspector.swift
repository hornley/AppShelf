import Foundation

enum XcodeProjectInspectionError: LocalizedError {
    case commandFailed(String, CommandOutput? = nil)
    case noEligibleScheme(CommandOutput? = nil)
    case ambiguousTargets(scheme: String, targets: [String], output: CommandOutput? = nil)

    var commandOutput: CommandOutput? {
        switch self {
        case .commandFailed(_, let output), .noEligibleScheme(let output): output
        case .ambiguousTargets(_, _, let output): output
        }
    }

    var failureLogCategory: FailureErrorCategory { .projectInspection }

    var errorDescription: String? {
        switch self {
        case .commandFailed(let detail, _): "Xcode could not inspect this project. Check that Xcode is installed and the project opens in Xcode. \(detail)"
        case .noEligibleScheme: "No scheme builds an iOS app. In Xcode, add a shared scheme with one iOS application target, then inspect again."
        case .ambiguousTargets(let scheme, let targets, _): "Scheme ‘\(scheme)’ contains multiple iOS app targets (\(targets.joined(separator: ", "))). Create a scheme with one app target."
        }
    }
}

protocol ProjectConfigurationTeamResolving: Sendable {
    func developmentTeam(projectURL: URL, kind: ProjectKind, scheme: String, configuration: String) async throws -> String?
}

struct XcodeProjectInspector: ProjectInspector, ProjectConfigurationTeamResolving {
    let commandRunner: any CommandRunning
    var xcodebuildURL = URL(fileURLWithPath: "/usr/bin/xcodebuild")

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        let containerFlag = kind == .xcodeProject ? "-project" : "-workspace"
        let list = try await run(arguments: ["-list", "-json", containerFlag, projectURL.path])
        let listData = Data(list.stdout.utf8)
        var lastOutput = list
        let parsedList: Any
        do { parsedList = try JSONSerialization.jsonObject(with: listData) }
        catch { throw XcodeProjectInspectionError.commandFailed("The scheme list was not valid JSON.", list) }
        guard let root = parsedList as? [String: Any] else {
            throw XcodeProjectInspectionError.commandFailed("The scheme list was not valid JSON.", list)
        }
        let key = kind == .xcodeProject ? "project" : "workspace"
        guard let container = root[key] as? [String: Any],
              let schemes = container["schemes"] as? [String], !schemes.isEmpty else {
            throw XcodeProjectInspectionError.noEligibleScheme(list)
        }
        let configurations = (container["configurations"] as? [String]) ?? ["Debug"]
        var eligible = [SchemeInspection]()
        var ambiguous: (String, [String])?
        for scheme in schemes {
            var usableConfigurations: [String] = []
            var firstTeam: String?
            var firstBundleIdentifier: String?
            var bundleIdentifiersByConfiguration: [String: String] = [:]
            var hasFirstEligibleConfiguration = false
            var targetNames = Set<String>()
            for configuration in configurations {
                let output = try await run(arguments: ["-showBuildSettings", "-json", "-scheme", scheme,
                                                        "-configuration", configuration, containerFlag, projectURL.path])
                lastOutput = output
                let parsedSettings: Any
                do { parsedSettings = try JSONSerialization.jsonObject(with: Data(output.stdout.utf8)) }
                catch { throw XcodeProjectInspectionError.commandFailed("Build settings for scheme \(scheme) were not valid JSON.", output) }
                guard let entries = parsedSettings as? [[String: Any]] else {
                    throw XcodeProjectInspectionError.commandFailed("Build settings for scheme \(scheme) were not valid JSON.", output)
                }
                let apps = entries.compactMap { entry -> (String, [String: Any])? in
                    guard let name = entry["target"] as? String,
                          let settings = entry["buildSettings"] as? [String: Any],
                          settings["PRODUCT_TYPE"] as? String == "com.apple.product-type.application",
                          (settings["SUPPORTED_PLATFORMS"] as? String ?? "").split(separator: " ").contains("iphoneos") else { return nil }
                    return (name, settings)
                }
                if apps.count > 1 { ambiguous = (scheme, apps.map(\.0)); break }
                if let app = apps.first {
                    targetNames.insert(app.0)
                    usableConfigurations.append(configuration)
                    if !hasFirstEligibleConfiguration {
                        firstTeam = app.1["DEVELOPMENT_TEAM"] as? String
                        firstBundleIdentifier = app.1["PRODUCT_BUNDLE_IDENTIFIER"] as? String
                        hasFirstEligibleConfiguration = true
                    }
                    if let bundleIdentifier = app.1["PRODUCT_BUNDLE_IDENTIFIER"] as? String,
                       !bundleIdentifier.isEmpty {
                        bundleIdentifiersByConfiguration[configuration] = bundleIdentifier
                    }
                }
            }
            if ambiguous != nil { break }
            if targetNames.count > 1 { ambiguous = (scheme, targetNames.sorted()); break }
            if !usableConfigurations.isEmpty {
                eligible.append(SchemeInspection(scheme: scheme, configurations: usableConfigurations, developmentTeam: firstTeam,
                                                 bundleIdentifier: firstBundleIdentifier,
                                                 bundleIdentifiersByConfiguration: bundleIdentifiersByConfiguration))
            }
        }
        if let ambiguous { throw XcodeProjectInspectionError.ambiguousTargets(scheme: ambiguous.0, targets: ambiguous.1, output: lastOutput) }
        guard !eligible.isEmpty else { throw XcodeProjectInspectionError.noEligibleScheme(lastOutput) }
        return ProjectInspection(schemes: eligible)
    }

    func developmentTeam(projectURL: URL, kind: ProjectKind, scheme: String, configuration: String) async throws -> String? {
        let flag = kind == .xcodeProject ? "-project" : "-workspace"
        let output = try await run(arguments: ["-showBuildSettings", "-json", "-scheme", scheme,
                                               "-configuration", configuration, flag, projectURL.path])
        let parsedSettings: Any
        do { parsedSettings = try JSONSerialization.jsonObject(with: Data(output.stdout.utf8)) }
        catch { throw XcodeProjectInspectionError.commandFailed("Build settings for scheme \(scheme) were not valid JSON.", output) }
        guard let entries = parsedSettings as? [[String: Any]] else {
            throw XcodeProjectInspectionError.commandFailed("Build settings for scheme \(scheme) were not valid JSON.", output)
        }
        let apps = entries.compactMap { entry -> [String: Any]? in
            guard let settings = entry["buildSettings"] as? [String: Any],
                  settings["PRODUCT_TYPE"] as? String == "com.apple.product-type.application",
                  (settings["SUPPORTED_PLATFORMS"] as? String ?? "").split(separator: " ").contains("iphoneos") else { return nil }
            return settings
        }
        guard apps.count == 1 else {
            if apps.count > 1 { throw XcodeProjectInspectionError.ambiguousTargets(scheme: scheme, targets: apps.compactMap { $0["TARGET_NAME"] as? String }, output: output) }
            throw XcodeProjectInspectionError.noEligibleScheme(output)
        }
        return apps[0]["DEVELOPMENT_TEAM"] as? String
    }

    private func run(arguments: [String]) async throws -> CommandOutput {
        do {
            let result = try await commandRunner.run(CommandRequest(executableURL: xcodebuildURL, arguments: arguments,
                                                                    workingDirectory: URL(fileURLWithPath: "/")))
            guard result.terminationStatus == 0 else {
                throw XcodeProjectInspectionError.commandFailed(result.stderr.isEmpty ? result.stdout : result.stderr, result)
            }
            return result
        } catch let error as XcodeProjectInspectionError { throw error }
        catch { throw XcodeProjectInspectionError.commandFailed(error.localizedDescription) }
    }
}
