import Foundation

struct FailureLogStore: Sendable {
    var directoryURL: URL

    func save(operationID: UUID, stage: OperationStage, message: String,
              commandOutput: CommandOutput? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let url = directoryURL.appendingPathComponent("operation-\(operationID.uuidString).log")
        var contents = "AppShelf operation \(operationID.uuidString)\nStage: \(stage.rawValue)\n\(Self.redact(message))\n"
        if let commandOutput {
            contents += "\nExit status: \(commandOutput.terminationStatus)\n"
            if !commandOutput.stderr.isEmpty { contents += "\nstderr (tail):\n\(Self.redact(commandOutput.stderr))\n" }
            if !commandOutput.stdout.isEmpty { contents += "\nstdout (tail):\n\(Self.redact(commandOutput.stdout))\n" }
        }
        try Data(contents.utf8).write(to: url, options: .atomic)
        return url
    }

    static func redact(_ text: String) -> String {
        var output: [String] = []
        var block: String?
        var quotedCredential: Character?
        var pendingCredentialValue = false
        for line in text.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            if let quote = quotedCredential {
                if containsUnescapedQuote(quote, in: line) { quotedCredential = nil }
                continue
            }
            if pendingCredentialValue {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                if let quote = firstQuote(in: line) {
                    pendingCredentialValue = false
                    if !containsUnescapedQuote(quote, in: String(line.drop(while: { $0.isWhitespace }).dropFirst())) {
                        quotedCredential = quote
                    }
                }
                continue
            }
            if let closing = block {
                if (closing == "environment" && (line.isEmpty || lower.contains("end environment") || lower.contains("end env"))) ||
                    (closing != "environment" && lower.contains(closing)) { block = nil }
                continue
            }
            if lower.contains("-----begin") {
                output.append("[redacted sensitive block]")
                if !lower.contains("-----end") { block = "-----end" }
                continue
            }
            if lower.contains("<?xml") || lower.contains("<plist") || lower.contains("embedded.mobileprovision") || lower.contains("provisioning profile") {
                output.append("[redacted sensitive block]")
                if (lower.contains("<plist") || lower.contains("<?xml") || lower.contains("embedded.mobileprovision") || lower.contains("provisioning profile")) && !lower.contains("</plist>") {
                    block = "</plist>"
                }
                continue
            }
            if lower.contains("<data") || lower.contains("<string") {
                output.append("[redacted sensitive block]")
                let tag = lower.contains("<data") ? "data" : "string"
                if !lower.contains("</\(tag)>") { block = "</\(tag)>" }
                continue
            }
            if lower.contains("environment variables:") || lower == "environment variables" || lower == "env:" {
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
            output.append(redactCredentials(in: line))
        }
        let retained = output.suffix(80).map { String($0.prefix(2000)) }.joined(separator: "\n")
        return prefixUTF8(retained, maximumBytes: 160_000)
    }

    private static func redactCredentials(in line: String) -> String {
        let lower = line.lowercased()
        let sensitiveMarkers = ["password", "private key", "private_key", "privatekey", "token", "secret", "api-key", "api_key", "apikey", "authorization", "auth", "bearer ", "basic "]
        if sensitiveMarkers.contains(where: lower.contains) { return "[redacted credential-bearing diagnostic]" }
        return String(line.prefix(2000))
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
