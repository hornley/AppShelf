import XCTest
@testable import AppShelf

final class FailureLogStoreTests: XCTestCase {
    func testFormatsTypedContextWithUTCDateAndExactDeviceIdentifier() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let id = UUID()
        let timestamp = ISO8601DateFormatter().date(from: "2026-12-05T11:12:13Z")!
        let context = FailureLogContext(
            operationKind: .installedAppsRefresh, category: .inventory,
            device: FailureDeviceContext(name: "Fixture iPhone", identifier: "00008110-EXACT-DEVICE-ID"),
            commandSummary: .devicectlDeviceInfoApps, timestamp: timestamp
        )
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: id, stage: .verifyingInstallation, message: "Inventory query failed",
            commandOutput: CommandOutput(stdout: "", stderr: "query failed", terminationStatus: 23), context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)

        let timestampLine = try XCTUnwrap(contents.split(separator: "\n").first { $0.hasPrefix("Timestamp (UTC): ") })
        let emittedTimestamp = String(timestampLine.dropFirst("Timestamp (UTC): ".count))
        let timestampParser = ISO8601DateFormatter()
        timestampParser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let parsedTimestamp = try XCTUnwrap(timestampParser.date(from: emittedTimestamp))
        XCTAssertEqual(parsedTimestamp, timestamp)
        XCTAssertTrue(contents.contains("Operation kind: installedAppsRefresh"))
        XCTAssertTrue(contents.contains("Stage: verifyingInstallation"))
        XCTAssertTrue(contents.contains("Error category: inventory"))
        XCTAssertTrue(contents.contains("Device name: Fixture iPhone"))
        XCTAssertTrue(contents.contains("Device identifier: 00008110-EXACT-DEVICE-ID"))
        XCTAssertTrue(contents.contains("Command: xcrun devicectl device info apps"))
        XCTAssertTrue(contents.contains("Exit status: 23"))
    }

    func testMissingContextFieldsAreUnavailableAndNoArgsAreSerialized() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let context = FailureLogContext(operationKind: .deviceDiscovery, category: .deviceDiscovery,
                                        timestamp: Date(timeIntervalSince1970: 0))
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .validating,
            message: "failed while running --device 00008110-ARGUMENT --output /private/project/result.json",
            commandOutput: CommandOutput(stdout: "device 00008110-ARGUMENT wrote --output /private/project/result.json", stderr: "CoreDevice could not connect", terminationStatus: 2),
            context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("Device name: unavailable"))
        XCTAssertTrue(contents.contains("Device identifier: unavailable"))
        XCTAssertTrue(contents.contains("Command: unavailable"))
        XCTAssertFalse(contents.contains("00008110-ARGUMENT"))
        XCTAssertFalse(contents.contains("/private/project"))
        XCTAssertTrue(contents.contains("CoreDevice could not connect"))
        XCTAssertTrue(contents.contains("Exit status: 2"))
    }

    func testMissingProcessStatusIsUnavailable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building, message: "Build failed",
            context: FailureLogContext(operationKind: .buildAndInstall, category: .build)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("Exit status: unavailable"))
    }

    func testSuccessfulProcessStatusIsPreservedWhenLaterValidationFails() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .verifyingInstallation, message: "Expected app was not present",
            commandOutput: CommandOutput(stdout: "inventory returned", stderr: "", terminationStatus: 0),
            context: FailureLogContext(operationKind: .buildAndInstall, category: .inventory,
                                       commandSummary: .devicectlDeviceInfoApps)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("Exit status: 0"))
    }

    func testStructuredFailureKeepsStderrAndDiagnosticSeparateAndRedactsTemporaryPath() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempPath = "/tmp/appshelf-devicectl-fixture.json"
        let output = CommandOutput(stdout: "response received", stderr: "CoreDevice: transport reset", terminationStatus: 0)
        let context = FailureLogContext(operationKind: .installedAppsRefresh, category: .inventory,
                                        commandSummary: .devicectlDeviceInfoApps, sensitivePaths: [tempPath])
        let log = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .verifyingInstallation, message: "Inventory response was unsuccessful",
            commandOutput: output, diagnostic: "Malformed envelope at \(tempPath): expected result.apps", context: context
        )
        let contents = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(contents.contains("stderr (tail):\nCoreDevice: transport reset"))
        XCTAssertTrue(contents.contains("diagnostic (tail):\nMalformed envelope at [redacted path]: expected result.apps"))
        XCTAssertTrue(contents.contains("stdout (tail):\nresponse received"))
        XCTAssertTrue(contents.contains("Exit status: 0"))
        XCTAssertFalse(contents.contains(tempPath))
    }

    func testRedactsSingleDashBuildArgumentsButKeepsFailureGuidance() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building,
            message: "Build failed: xcodebuild -scheme PrivateScheme -configuration Debug",
            commandOutput: CommandOutput(stdout: "xcodebuild -scheme PrivateScheme -configuration Debug", stderr: "Review the build settings.", terminationStatus: 65),
            context: FailureLogContext(operationKind: .buildAndInstall, category: .build)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertFalse(contents.contains("PrivateScheme"))
        XCTAssertFalse(contents.contains("Debug"))
        XCTAssertTrue(contents.contains("Build failed: xcodebuild [redacted process arguments]"))
        XCTAssertTrue(contents.contains("Review the build settings."))
    }

    func testRedactsHexDeviceIdentifierFromDiagnosticsButKeepsStructuredIdentifier() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let identifier = "00008110A1B2C3D4E5F678901234567890ABCDEF"
        let context = FailureLogContext(
            operationKind: .installedAppsRefresh, category: .inventory,
            device: FailureDeviceContext(name: "Fixture iPhone", identifier: identifier),
            commandSummary: .devicectlDeviceInfoApps
        )
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .verifyingInstallation,
            message: "Could not query device \(identifier)",
            commandOutput: CommandOutput(stdout: "device \(identifier) unavailable", stderr: "Connection failed", terminationStatus: 1),
            context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("Device identifier: \(identifier)"))
        XCTAssertEqual(contents.components(separatedBy: identifier).count - 1, 1)
        XCTAssertTrue(contents.contains("[redacted device identifier]"))
    }

    func testRedactsUnpatternedDeviceIdentifierFromMessageStdoutAndStderr() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let identifier = "fixtureDevice42"
        let context = FailureLogContext(
            operationKind: .installedAppsRefresh, category: .inventory,
            device: FailureDeviceContext(name: "Fixture iPhone", identifier: identifier),
            commandSummary: .devicectlDeviceInfoApps
        )
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .verifyingInstallation,
            message: "Could not query device \(identifier)",
            commandOutput: CommandOutput(stdout: "stdout \(identifier)", stderr: "stderr \(identifier)", terminationStatus: 1),
            context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("Device identifier: \(identifier)"))
        XCTAssertEqual(contents.components(separatedBy: identifier).count - 1, 1)
        XCTAssertTrue(contents.contains("Could not query device [redacted device identifier]"))
        XCTAssertTrue(contents.contains("stdout [redacted device identifier]"))
        XCTAssertTrue(contents.contains("stderr [redacted device identifier]"))
    }

    func testRedactsExactDeviceIdentifierBeforeDiagnosticLineTruncation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let identifier = "arbitraryFixtureDeviceIdentifier42"
        let prefix = String(repeating: "x", count: 1990)
        let context = FailureLogContext(
            operationKind: .installedAppsRefresh, category: .inventory,
            device: FailureDeviceContext(name: "Fixture iPhone", identifier: identifier),
            commandSummary: .devicectlDeviceInfoApps
        )
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .verifyingInstallation,
            message: prefix + identifier,
            commandOutput: CommandOutput(stdout: prefix + identifier, stderr: prefix + identifier, terminationStatus: 1),
            context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertEqual(contents.components(separatedBy: identifier).count - 1, 1)
        XCTAssertTrue(contents.contains("Device identifier: \(identifier)"))
        let diagnosticLines = contents.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        XCTAssertEqual(diagnosticLines.count, 3)
        let expectedTruncatedLine = prefix + String("[redacted device identifier]".prefix(10))
        XCTAssertTrue(diagnosticLines.allSatisfy { $0 == expectedTruncatedLine })
        XCTAssertTrue(diagnosticLines.allSatisfy { $0.count <= 2_000 })
        XCTAssertTrue(diagnosticLines.allSatisfy { !$0.contains(String(identifier.prefix(10))) })
    }

    func testRedactsHomeProjectBuildAndTemporaryPathsButKeepsOrdinaryGuidance() throws {
        let home = NSHomeDirectory()
        let project = "/fixture/projects/PrivateApp"
        let build = "/fixture/derived/Build"
        let temporary = "/fixture/tmp/output.json"
        let context = FailureLogContext(operationKind: .buildAndInstall, category: .build,
                                        sensitivePaths: [project, build, "/fixture/tmp"])
        let store = FailureLogStore(directoryURL: FileManager.default.temporaryDirectory)
        let text = "home: \(home)/Library/Data project: \(project) build: \(build) temp: \(temporary)\nReview the Xcode build settings."
        let result = try store.save(operationID: UUID(), stage: .building, message: text, context: context)
        let contents = try String(contentsOf: result, encoding: .utf8)
        for path in [home, project, build, "/fixture/tmp"] { XCTAssertFalse(contents.contains(path)) }
        XCTAssertTrue(contents.contains("redacted path"), contents)
        XCTAssertTrue(contents.contains("Review the Xcode build settings."))
    }

    func testRedactsPathThatCrossesOrdinaryLineTruncationBoundary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suppliedPath = "/fixture/projects/PrivateApp"
        let context = FailureLogContext(operationKind: .buildAndInstall, category: .build,
                                        sensitivePaths: [suppliedPath])
        let text = String(repeating: "x", count: 1980) + suppliedPath + String(repeating: "y", count: 80)
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building, message: text, context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertFalse(contents.contains("/fixture/projects/PrivateApp"))
        XCTAssertTrue(contents.contains("[redacted path]"))
        let diagnosticLine = try XCTUnwrap(contents.split(separator: "\n").first { $0.hasPrefix("xxxx") })
        XCTAssertLessThanOrEqual(diagnosticLine.count, 2000)
    }

    func testBroadSensitivePathsDoNotEraseGuidanceAndValidPathsStillRedact() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let validPath = "/fixture/projects/PrivateApp"
        let context = FailureLogContext(operationKind: .buildAndInstall, category: .build,
                                        sensitivePaths: ["", "/", ".", "..", "/Users", validPath])
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building,
            message: "Review build settings at /Users; project: \(validPath).",
            context: context
        )
        let contents = try String(contentsOf: path, encoding: .utf8)

        XCTAssertTrue(contents.contains("Review build settings at /Users;"))
        XCTAssertFalse(contents.contains(validPath))
        XCTAssertTrue(contents.contains("[redacted path]"))
    }

    func testDiagnosticStreamRetainsOnlyLast80Lines() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = (1...82).map { "line-\($0)" }.joined(separator: "\n")
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building, message: "Failure",
            commandOutput: CommandOutput(stdout: output, stderr: "", terminationStatus: 1)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        let stdout = try XCTUnwrap(contents.components(separatedBy: "stdout (tail):\n").last)
        let lines = stdout.split(separator: "\n")

        XCTAssertEqual(lines.count, 80)
        XCTAssertEqual(lines.first, "line-3")
        XCTAssertEqual(lines.last, "line-82")
    }

    func testDiagnosticLinesAreLimitedTo2000Characters() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = String(repeating: "x", count: 2_500)
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building, message: "Failure",
            commandOutput: CommandOutput(stdout: output, stderr: "", terminationStatus: 1)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        let stdout = try XCTUnwrap(contents.components(separatedBy: "stdout (tail):\n").last)
        let line = try XCTUnwrap(stdout.split(separator: "\n").first)

        XCTAssertEqual(line.count, 2_000)
    }

    func testRedactedDiagnosticStreamIsLimitedTo160000UTF8Bytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = Array(repeating: String(repeating: "é", count: 2_000), count: 80).joined(separator: "\n")
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building, message: "Failure",
            commandOutput: CommandOutput(stdout: output, stderr: "", terminationStatus: 1)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        let stdoutSection = try XCTUnwrap(contents.components(separatedBy: "stdout (tail):\n").last)
        let stream = String(try XCTUnwrap(stdoutSection.dropLast()))
        let lines = stream.split(separator: "\n")

        XCTAssertLessThanOrEqual(stream.utf8.count, 160_000)
        XCTAssertGreaterThanOrEqual(stream.utf8.count, 159_999)
        XCTAssertEqual(lines.count, 40)
        XCTAssertTrue(lines.allSatisfy { $0.count <= 2_000 && $0.utf8.count <= 4_000 })
    }

    func testProcessArgumentRedactionCannotExpandDiagnosticPast160000UTF8Bytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = (Array(repeating: String(repeating: "é", count: 2_000), count: 39) +
            [String(repeating: "é", count: 1_970) + " -a"]).joined(separator: "\n")
        let path = try FailureLogStore(directoryURL: directory).save(
            operationID: UUID(), stage: .building, message: "Failure",
            commandOutput: CommandOutput(stdout: output, stderr: "", terminationStatus: 1)
        )
        let contents = try String(contentsOf: path, encoding: .utf8)
        let stdoutSection = try XCTUnwrap(contents.components(separatedBy: "stdout (tail):\n").last)
        let stream = String(try XCTUnwrap(stdoutSection.dropLast()))
        let lines = stream.split(separator: "\n")

        XCTAssertLessThanOrEqual(stream.utf8.count, 160_000)
        XCTAssertEqual(lines.count, 40)
        XCTAssertTrue(lines.allSatisfy { $0.count <= 2_000 })
        XCTAssertTrue(stream.contains("[redacted process a"))
        XCTAssertFalse(stream.contains(" -a"))
    }

    func testSavingTwiceAtomicallyLeavesTheCompleteLatestLog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let operationID = UUID()
        let store = FailureLogStore(directoryURL: directory)
        let firstPath = try store.save(operationID: operationID, stage: .building, message: "First complete failure")
        let secondPath = try store.save(operationID: operationID, stage: .installing, message: "Second complete failure")

        XCTAssertEqual(firstPath, secondPath)
        let contents = try String(contentsOf: secondPath, encoding: .utf8)
        XCTAssertTrue(contents.contains("Stage: installing"))
        XCTAssertTrue(contents.contains("Second complete failure"))
        XCTAssertFalse(contents.contains("First complete failure"))
    }

    func testExistingCredentialAndProvisioningRedactionRemainsActive() {
        let result = FailureLogStore.redact("API_TOKEN=fixture-secret\n<plist>private profile payload</plist>\nUseful signing guidance")
        XCTAssertFalse(result.contains("fixture-secret"))
        XCTAssertFalse(result.contains("private profile payload"))
        XCTAssertTrue(result.contains("redacted"))
        XCTAssertTrue(result.contains("Useful signing guidance"))
    }
}
