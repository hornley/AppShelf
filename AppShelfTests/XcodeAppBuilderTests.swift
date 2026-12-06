import Foundation
import XCTest
@testable import AppShelf

private actor ScriptedCommands: CommandRunning {
    var outputs: [CommandOutput]
    private(set) var requests: [CommandRequest] = []
    init(_ outputs: [CommandOutput]) { self.outputs = outputs }
    func run(_ request: CommandRequest) async throws -> CommandOutput {
        requests.append(request)
        return outputs.removeFirst()
    }
    func recorded() -> [CommandRequest] { requests }
}

final class XcodeAppBuilderTests: XCTestCase {
    func testSettingsAndBuildUseSameSafeArgumentsAndReportedProductPath() async throws {
        let settings = #"[{"buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos iphonesimulator","FULL_PRODUCT_NAME":"My App.app","TARGET_BUILD_DIR":"/tmp/Derived Data/Build/Products/Debug-iphoneos"}}]"#
        let runner = ScriptedCommands([
            CommandOutput(stdout: settings, stderr: "", terminationStatus: 0),
            CommandOutput(stdout: "built", stderr: "", terminationStatus: 0)
        ])
        let project = TrustedProject(name: "Fixture", kind: .xcodeWorkspace,
            bookmark: ProjectBookmark(data: Data(), displayPath: "/tmp/project with space.xcworkspace", isStale: false),
            buildSettings: ProjectBuildSettings(scheme: "My Scheme", configuration: "Release"), trustedForBuildScripts: true)
        let derived = URL(fileURLWithPath: "/tmp/Derived Data")
        let request = BuildRequest(project: project, projectURL: URL(fileURLWithPath: "/tmp/project with space.xcworkspace"),
            derivedDataURL: derived, destinationDeviceID: "device with spaces")
        let output = try await XcodeAppBuilder(commandRunner: runner).build(request)
        let requests = await runner.recorded()
        let common = ["-workspace", request.projectURL.path, "-scheme", "My Scheme", "-configuration", "Release",
                      "-derivedDataPath", derived.path, "-destination", "id=device with spaces", "-allowProvisioningUpdates"]
        XCTAssertEqual(Array(requests[0].arguments.prefix(common.count)), common)
        XCTAssertEqual(Array(requests[1].arguments.prefix(common.count)), common)
        XCTAssertTrue(requests[0].arguments.suffix(2).elementsEqual(["-showBuildSettings", "-json"]))
        XCTAssertEqual(requests[1].arguments.last, "build")
        XCTAssertEqual(output.appURL.path, "/tmp/Derived Data/Build/Products/Debug-iphoneos/My App.app")
    }

    func testAmbiguousAppTargetsFailBeforeBuild() async throws {
        let row = #"{"buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","FULL_PRODUCT_NAME":"App.app","TARGET_BUILD_DIR":"/tmp"}}"#
        let runner = ScriptedCommands([CommandOutput(stdout: "[\(row),\(row)]", stderr: "", terminationStatus: 0)])
        let request = builderRequest()
        do { _ = try await XcodeAppBuilder(commandRunner: runner).build(request); XCTFail("Expected ambiguity error") }
        catch let error as OperationError {
            XCTAssertEqual(error.category, .build)
            XCTAssertTrue(error.diagnostic?.contains("exactly one runnable iPhone app target") == true)
        }
        let requests = await runner.recorded()
        XCTAssertEqual(requests.count, 1)
    }

    func testBuildFailureRetainsLongSourcePathUntilContextAwareLogRedaction() async throws {
        let longProjectPath = URL(fileURLWithPath: "/tmp/" + String(repeating: "p", count: 2100) + ".xcodeproj")
        let request = builderRequest(projectURL: longProjectPath)
        let sourcePath = request.projectURL.path
        let diagnostic = "Compile failed at \(sourcePath)"
        let settings = #"[{"buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","FULL_PRODUCT_NAME":"App.app","TARGET_BUILD_DIR":"/tmp/Products"}}]"#
        let runner = ScriptedCommands([
            CommandOutput(stdout: settings, stderr: "", terminationStatus: 0),
            CommandOutput(stdout: "", stderr: diagnostic, terminationStatus: 65)
        ])
        let error: OperationError
        do {
            _ = try await XcodeAppBuilder(commandRunner: runner).build(request)
            XCTFail("Expected build failure")
            return
        } catch let caught as OperationError {
            error = caught
        }
        XCTAssertEqual(error.diagnostic, diagnostic)
        XCTAssertTrue(error.localizedDescription.hasPrefix("Xcode could not build the app."))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let logURL = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .building,
            error: error, context: FailureLogContext(operationKind: .buildAndInstall, category: .build,
                commandSummary: .xcodebuild, sensitivePaths: [request.projectURL.path]))
        let log = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertFalse(log.contains(request.projectURL.path))
        XCTAssertFalse(log.contains(String(repeating: "p", count: 100)))
        XCTAssertTrue(log.contains("Compile failed at [redacted path]"))
    }

    func testMissingXcodeReportsActionableError() async throws {
        let runner = ScriptedCommands([])
        do {
            _ = try await XcodeAppBuilder(commandRunner: runner, xcodebuildURL: URL(fileURLWithPath: "/missing/xcodebuild")).build(builderRequest())
            XCTFail("Expected missing Xcode error")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Xcode command line tools")) }
        let requests = await runner.recorded()
        XCTAssertTrue(requests.isEmpty)
    }

    private func builderRequest(projectURL: URL = URL(fileURLWithPath: "/tmp/project.xcodeproj")) -> BuildRequest {
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
            bookmark: ProjectBookmark(data: Data(), displayPath: projectURL.path, isStale: false),
            buildSettings: ProjectBuildSettings(scheme: "Fixture", configuration: "Debug"), trustedForBuildScripts: true)
        return BuildRequest(project: project, projectURL: projectURL,
            derivedDataURL: URL(fileURLWithPath: "/tmp/Derived Data"), destinationDeviceID: "device")
    }
}
