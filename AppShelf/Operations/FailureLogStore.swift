import Foundation

struct FailureLogStore: Sendable {
    var directoryURL: URL

    /// Writes a friendly summary and keeps any raw failure detail in the redacted
    /// local log, never in the alert text.
    func save(operationID: UUID, stage: OperationStage, error: OperationError,
              context: FailureLogContext? = nil) throws -> URL {
        try write(operationID: operationID, stage: stage, message: error.localizedDescription,
                  stdout: error.failureCommandOutput?.stdout, stderr: error.failureCommandOutput?.stderr,
                  diagnostic: error.diagnostic, terminationStatus: error.failureCommandOutput.map(\.terminationStatus), context: context)
    }

    func save(operationID: UUID, stage: OperationStage, message: String,
              commandOutput: CommandOutput? = nil, diagnostic: String? = nil,
              context: FailureLogContext? = nil) throws -> URL {
        try write(operationID: operationID, stage: stage, message: message,
                  stdout: commandOutput?.stdout, stderr: commandOutput?.stderr, diagnostic: diagnostic,
                  terminationStatus: commandOutput.map(\.terminationStatus), context: context)
    }

    private func write(operationID: UUID, stage: OperationStage, message: String,
                       stdout: String? = nil, stderr: String? = nil,
                       diagnostic: String? = nil, terminationStatus: Int32?, context: FailureLogContext?) throws -> URL {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let url = directoryURL.appendingPathComponent("operation-\(operationID.uuidString).log")
        let paths = ([NSHomeDirectory()] + (context?.sensitivePaths ?? [])).filter(Self.isRedactablePath)
        let deviceIdentifier = context?.device?.identifier
        let redact: (String) -> String = { Self.redact($0, sensitivePaths: paths) }
        var contents = "AppShelf operation \(operationID.uuidString)\n"
        if let context {
            contents += "Timestamp (UTC): \(Self.timestamp(context.timestamp))\n"
            contents += "Operation kind: \(context.operationKind.rawValue)\n"
        } else {
            contents += "Timestamp (UTC): unavailable\nOperation kind: unavailable\n"
        }
        contents += "Stage: \(stage.rawValue)\n"
        if let context {
            contents += "Error category: \(context.category.rawValue)\n"
            contents += "Device name: \(context.device.map { redact($0.name) } ?? "unavailable")\n"
            contents += "Device identifier: \(context.device?.identifier ?? "unavailable")\n"
            contents += "Command: \(context.commandSummary?.rawValue ?? "unavailable")\n"
        } else {
            contents += "Error category: unavailable\nDevice name: unavailable\nDevice identifier: unavailable\nCommand: unavailable\n"
        }
        contents += "\(redactDiagnostic(message, sensitivePaths: paths, deviceIdentifier: deviceIdentifier))\n"
        contents += "\nExit status: \(terminationStatus.map(String.init) ?? "unavailable")\n"
        if let stderr, !stderr.isEmpty { contents += "\nstderr (tail):\n\(redactDiagnostic(stderr, sensitivePaths: paths, deviceIdentifier: deviceIdentifier))\n" }
        if let diagnostic, !diagnostic.isEmpty { contents += "\ndiagnostic (tail):\n\(redactDiagnostic(diagnostic, sensitivePaths: paths, deviceIdentifier: deviceIdentifier))\n" }
        if let stdout, !stdout.isEmpty { contents += "\nstdout (tail):\n\(redactDiagnostic(stdout, sensitivePaths: paths, deviceIdentifier: deviceIdentifier))\n" }
        try Data(contents.utf8).write(to: url, options: .atomic)
        return url
    }

    static func redact(_ text: String) -> String {
        redact(text, sensitivePaths: [NSHomeDirectory()])
    }

    private func redactDiagnostic(_ text: String, sensitivePaths: [String], deviceIdentifier: String? = nil) -> String {
        var source = text
        if let deviceIdentifier, !deviceIdentifier.isEmpty {
            source = source.replacingOccurrences(of: deviceIdentifier, with: "[redacted device identifier]")
        }
        let cleaned = Self.redact(source, sensitivePaths: sensitivePaths)
        let transformed = cleaned.components(separatedBy: .newlines).map { line in
            guard let option = line.range(of: #"(?<!\S)-{1,2}[A-Za-z][A-Za-z0-9_-]*"#, options: .regularExpression) else {
                return Self.redactDeviceIdentifiers(line)
            }
            return Self.redactDeviceIdentifiers(String(line[..<option.lowerBound])) + "[redacted process arguments]"
        }.map { String($0.prefix(2000)) }.joined(separator: "\n")
        return Self.prefixUTF8(transformed, maximumBytes: 160_000)
    }

    private static func redactDeviceIdentifiers(_ line: String) -> String {
        // CoreDevice identifiers vary in shape; retain the known UDID forms to avoid leaking them.
        let patterns = [
            #"\b[0-9A-Fa-f]{40}\b"#,
            #"\b[0-9A-Fa-f]{8}-[A-Za-z0-9-]{6,}\b"#
        ]
        return patterns.reduce(line) { result, pattern in
            result.replacingOccurrences(of: pattern, with: "[redacted device identifier]", options: .regularExpression)
        }
    }

    private static func redact(_ text: String, sensitivePaths: [String]) -> String {
        var output: [String] = []
        var block: String?
        var quotedCredential: Character?
        var pendingCredentialValue = false
        var pendingProfileValue = false
        for line in text.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            if let quote = quotedCredential {
                if containsUnescapedQuote(quote, in: line) { quotedCredential = nil }
                continue
            }
            if pendingCredentialValue {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                if isSensitiveHeader(lower) {
                    pendingCredentialValue = false
                } else {
                    pendingCredentialValue = false
                    if let quote = firstQuote(in: line) {
                        if !containsUnescapedQuote(quote, in: String(line.drop(while: { $0.isWhitespace }).dropFirst())) {
                            quotedCredential = quote
                        }
                    }
                    output.append("[redacted credential-bearing diagnostic]")
                    continue
                }
            }
            if pendingProfileValue {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                pendingProfileValue = false
                if !isSensitiveHeader(lower) {
                    output.append("[redacted sensitive diagnostic]")
                    continue
                }
            }
            if let closing = block {
                if (closing == "environment" && isEnvironmentTerminator(line)) ||
                    (closing != "environment" && lower.contains(closing)) { block = nil }
                continue
            }
            if isEmptyPrivateKeyHeader(lower) {
                output.append("[redacted sensitive diagnostic]")
                pendingCredentialValue = true
                continue
            }
            if lower.contains("-----begin") {
                output.append("[redacted sensitive block]")
                if !lower.contains("-----end") { block = "-----end" }
                continue
            }
            if lower.contains("<?xml") || lower.contains("<plist") {
                output.append("[redacted sensitive block]")
                if !lower.contains("</plist>") {
                    block = "</plist>"
                }
                continue
            }
            if lower.contains("embedded.mobileprovision") || lower.contains("provisioning profile uuid") {
                output.append("[redacted sensitive diagnostic]")
                let valueStart = line.firstIndex(where: { $0 == ":" || $0 == "=" })
                if let valueStart,
                   line[line.index(after: valueStart)...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pendingProfileValue = true
                }
                continue
            }
            if lower.contains("<data") || lower.contains("<string") {
                output.append("[redacted sensitive block]")
                let tag = lower.contains("<data") ? "data" : "string"
                if !lower.contains("</\(tag)>") { block = "</\(tag)>" }
                continue
            }
            if isEnvironmentHeader(lower) {
                output.append("[redacted environment block]")
                block = "environment"
                continue
            }
            if lower.contains("private key") || lower.contains("privatekey") ||
                lower.contains("developer_team") ||
                lower.contains("teamidentifier") || lower.contains("application-identifier") || lower.contains("<dict>") {
                output.append("[redacted sensitive diagnostic]")
                if lower.contains("<dict>") && !lower.contains("</dict>") { block = "</dict>" }
                continue
            }
            if let quote = openCredentialQuote(in: line) {
                output.append("[redacted credential-bearing diagnostic]")
                quotedCredential = quote
                continue
            }
            if hasPendingCredentialValue(in: line) {
                output.append("[redacted credential-bearing diagnostic]")
                pendingCredentialValue = true
                continue
            }
            output.append(String(Self.redactDeviceIdentifiers(redactPaths(in: redactCredentials(in: line), paths: sensitivePaths)).prefix(2000)))
        }
        let retained = output.suffix(80).map { String($0.prefix(2000)) }.joined(separator: "\n")
        return prefixUTF8(retained, maximumBytes: 160_000)
    }

    private static func redactPaths(in text: String, paths: [String]) -> String {
        paths.filter(isRedactablePath).sorted { $0.count > $1.count }.reduce(text) { result, path in
            result.replacingOccurrences(of: path, with: "[redacted path]", options: [.caseInsensitive])
        }
    }

    private static func isRedactablePath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path != "/" else { return false }
        let components = path.split(separator: "/")
        return components.count >= 2 && !components.contains(".") && !components.contains("..")
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private static func isEnvironmentHeader(_ lower: String) -> Bool {
        lower.contains("environment variables:") || lower == "environment variables" || lower == "env:"
    }

    private static func isEnvironmentTerminator(_ line: String) -> Bool {
        let terminator = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["end environment variables", "end environment", "end env"].contains(terminator)
    }

    private static func isSensitiveHeader(_ lower: String) -> Bool {
        hasPendingCredentialValue(in: lower) || isEmptyPrivateKeyHeader(lower) || isEnvironmentHeader(lower) || lower.contains("-----begin") || lower.contains("<?xml") ||
            lower.contains("<plist") || lower.contains("<data") || lower.contains("<string") ||
            lower.contains("embedded.mobileprovision") || lower.contains("provisioning profile") ||
            lower.contains("private key") || lower.contains("privatekey") || lower.contains("developer_team") ||
            lower.contains("teamidentifier") || lower.contains("application-identifier") || lower.contains("<dict>")
    }

    private static func isEmptyPrivateKeyHeader(_ lower: String) -> Bool {
        (lower.contains("private key") || lower.contains("private_key") || lower.contains("privatekey")) &&
            hasPendingCredentialValue(in: lower)
    }

    private static func redactCredentials(in line: String) -> String {
        let lower = line.lowercased()
        let sensitiveMarkers = ["password", "private key", "private_key", "privatekey", "token", "secret", "api-key", "api_key", "apikey", "authorization", "auth", "bearer ", "basic "]
        if sensitiveMarkers.contains(where: lower.contains) { return "[redacted credential-bearing diagnostic]" }
        return line
    }

    private static func openCredentialQuote(in line: String) -> Character? {
        let markers = ["password", "private key", "private_key", "privatekey", "token", "secret", "api-key", "api_key", "apikey", "authorization", "auth", "bearer ", "basic "]
        guard let marker = markers.compactMap({ line.range(of: $0, options: .caseInsensitive) }).min(by: { $0.lowerBound < $1.lowerBound }),
              let delimiter = line[marker.upperBound...].firstIndex(where: { $0 == ":" || $0 == "=" }) else { return nil }
        let value = line[line.index(after: delimiter)...].drop(while: \.isWhitespace)
        guard let first = value.first, first == "\"" || first == "'",
              !containsUnescapedQuote(first, in: String(value.dropFirst())) else { return nil }
        return first
    }

    private static func hasPendingCredentialValue(in line: String) -> Bool {
        let markers = ["password", "private key", "private_key", "privatekey", "token", "secret", "api-key", "api_key", "apikey", "authorization", "auth", "bearer ", "basic "]
        guard let marker = markers.compactMap({ line.range(of: $0, options: .caseInsensitive) }).min(by: { $0.lowerBound < $1.lowerBound }),
              let delimiter = line[marker.upperBound...].firstIndex(where: { $0 == ":" || $0 == "=" }) else { return false }
        let value = line[line.index(after: delimiter)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.trimmingCharacters(in: CharacterSet(charactersIn: ",")).isEmpty
    }

    private static func firstQuote(in line: String) -> Character? {
        for character in line where !character.isWhitespace {
            if character == "\"" || character == "'" { return character }
            return nil
        }
        return nil
    }

    private static func containsUnescapedQuote(_ quote: Character, in text: String) -> Bool {
        var escaped = false
        for character in text {
            if escaped { escaped = false; continue }
            if character == "\\" { escaped = true; continue }
            if character == quote { return true }
        }
        return false
    }

    private static func prefixUTF8(_ text: String, maximumBytes: Int) -> String {
        var result = ""
        var byteCount = 0
        for character in text {
            let size = character.utf8.count
            guard byteCount + size <= maximumBytes else { break }
            result.append(character)
            byteCount += size
        }
        return result
    }
}
