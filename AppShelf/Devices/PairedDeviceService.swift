import Foundation

struct PairedDeviceService: DeviceService {
    private let commandRunner: any CommandRunning
    private let xcrunURL: URL
    init(commandRunner: any CommandRunning, xcrunURL: URL = URL(fileURLWithPath: "/usr/bin/xcrun")) {
        self.commandRunner = commandRunner
        self.xcrunURL = xcrunURL
    }

    func discoverPairedDevices() async throws -> [DeviceSelection] {
        let data = try await runJSON(arguments: ["devicectl", "list", "devices"])
        let root = try Self.object(data)
        guard Self.outcome(root) == "success" else {
            throw Self.failure(root, fallback: "Xcode could not list devices. Reconnect the iPhone and check its pairing in Xcode.")
        }
        guard let result = root["result"] as? [String: Any], let devices = result["devices"] as? [[String: Any]] else {
            throw DeviceServiceError.invalidResponse("The device list did not contain a result.devices array.")
        }

        return try devices.compactMap { device in
            guard let identifier = Self.string(device["identifier"]),
                  let properties = device["deviceProperties"] as? [String: Any],
                  let name = Self.string(properties["name"]),
                  let hardware = device["hardwareProperties"] as? [String: Any],
                  let platform = Self.string(hardware["platform"]),
                  let connection = device["connectionProperties"] as? [String: Any],
                  let pairing = Self.string(connection["pairingState"]),
                  let tunnelState = Self.string(connection["tunnelState"]) else {
                throw DeviceServiceError.invalidResponse("A device record is missing its identifier, name, platform, pairing state, or connection state.")
            }
            guard platform.caseInsensitiveCompare("iOS") == .orderedSame, pairing == "paired" else { return nil }
            let state: DeviceConnectionState = tunnelState == "connected" ? .connected : .disconnected
            let lockValue = Self.string(properties["lockState"]) ?? Self.string(device["lockState"])
            let isLocked: Bool? = lockValue.flatMap {
                if $0.caseInsensitiveCompare("locked") == .orderedSame { return true }
                if $0.caseInsensitiveCompare("unlocked") == .orderedSame { return false }
                return nil
            }
            return DeviceSelection(
                id: identifier,
                name: name,
                platform: platform,
                pairingState: pairing,
                lastObservation: DeviceObservation(
                    observedAt: Date(),
                    connectionState: state,
                    transport: Self.string(connection["transportType"]),
                    isLocked: isLocked
                )
            )
        }
    }

    func listApps(deviceID: String) async throws -> [DeviceApp] {
        guard !deviceID.isEmpty else {
            throw DeviceServiceError.invalidResponse("A stable device identifier is required to list installed apps.")
        }
        let data = try await runJSON(arguments: ["devicectl", "device", "info", "apps", "--device", deviceID])
        let root = try Self.successfulRoot(data)
        guard let result = root["result"] as? [String: Any], let apps = result["apps"] as? [[String: Any]] else {
            throw DeviceServiceError.invalidResponse("The installed app response did not contain a result.apps array.")
        }
        return try apps.map { app in
            guard let bundleID = Self.string(app["bundleIdentifier"]) ?? Self.string(app["bundleID"]) else {
                throw DeviceServiceError.invalidResponse("An installed app record is missing its bundle identifier.")
            }
            let displayName = Self.string(app["displayName"]) ?? Self.string(app["name"]) ?? Self.string(app["CFBundleDisplayName"])
            let version = Self.string(app["version"]) ?? Self.string(app["shortVersion"]) ?? Self.string(app["CFBundleShortVersionString"])
            var metadata: [String: String] = [:]
            for key in ["appType", "platform", "isRemovable"] {
                if let value = Self.string(app[key]) { metadata[key] = value }
                else if let value = app[key] as? NSNumber { metadata[key] = value.stringValue }
            }
            return DeviceApp(bundleID: bundleID, displayName: displayName, version: version, metadata: metadata.isEmpty ? nil : metadata)
        }
    }

    func removeApp(bundleID: String, deviceID: String) async throws {
        guard !deviceID.isEmpty, !bundleID.isEmpty else {
            throw DeviceServiceError.invalidResponse("A stable device identifier and exact bundle identifier are required to remove an app.")
        }
        let data = try await runJSON(arguments: ["devicectl", "device", "uninstall", "app", "--device", deviceID, bundleID])
        _ = try Self.successfulRoot(data)
    }

    func install(appURL: URL, deviceID: String) async throws {
        let data = try await runJSON(arguments: ["devicectl", "device", "install", "app", "--device", deviceID, appURL.path])
        _ = try Self.successfulRoot(data)
    }

    func launch(bundleID: String, deviceID: String) async throws {
        let data = try await runJSON(arguments: ["devicectl", "device", "process", "launch", "--device", deviceID, bundleID])
        _ = try Self.successfulRoot(data)
    }

    private func runJSON(arguments: [String]) async throws -> Data {
        let fileManager = FileManager.default
        let outputURL = fileManager.temporaryDirectory.appendingPathComponent("appshelf-devicectl-\(UUID().uuidString).json")
        defer { try? fileManager.removeItem(at: outputURL) }
        let fullArguments = arguments + ["--json-output", outputURL.path]
        let output = try await commandRunner.run(CommandRequest(executableURL: xcrunURL, arguments: fullArguments, workingDirectory: fileManager.temporaryDirectory))
        guard output.terminationStatus == 0 else {
            let detail = output.stderr.isEmpty ? output.stdout : output.stderr
            if detail.localizedCaseInsensitiveContains("not found") || detail.localizedCaseInsensitiveContains("no such file") {
                throw DeviceServiceError.toolUnavailable("Install or select Xcode, then reconnect the paired iPhone.")
            }
            throw DeviceServiceError.commandFailed(detail.isEmpty ? "devicectl exited with status \(output.terminationStatus)." : FailureLogStore.redact(detail))
        }
        do { return try Data(contentsOf: outputURL) }
        catch { throw DeviceServiceError.invalidResponse("devicectl did not write its JSON output file. Check the active Xcode installation.") }
    }

    private static func successfulRoot(_ data: Data) throws -> [String: Any] {
        let root = try object(data)
        guard outcome(root) == "success" else {
            throw failure(root, fallback: "devicectl reported an unsuccessful operation.")
        }
        return root
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        do {
            guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DeviceServiceError.invalidResponse("The devicectl JSON root must be an object.")
            }
            return value
        } catch let error as DeviceServiceError { throw error }
        catch { throw DeviceServiceError.invalidResponse("devicectl returned malformed JSON: \(error.localizedDescription)") }
    }

    private static func failure(_ root: [String: Any], fallback: String) -> DeviceServiceError {
        let errors = root["error"] as? [String: Any]
        let message = FailureLogStore.redact(string(errors?["message"]) ?? string(root["message"]) ?? fallback)
        return .commandFailed(message)
    }

    private static func outcome(_ root: [String: Any]) -> String? {
        let info = root["info"] as? [String: Any]
        return string(info?["outcome"])
    }

    private static func string(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty else { return nil }
        return value
    }
}

enum DeviceServiceError: LocalizedError {
    case toolUnavailable(String)
    case commandFailed(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .toolUnavailable(let guidance): return "The Xcode device tool is unavailable. \(guidance)"
        case .commandFailed(let detail): return "Device operation failed. \(detail)"
        case .invalidResponse(let detail): return "Could not read the device response. \(detail)"
        }
    }
}
