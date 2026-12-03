import XCTest
@testable import AppShelf

private actor InspectorCommandStub: CommandRunning {
    var outputs: [CommandOutput]
    var requests: [CommandRequest] = []
    init(_ outputs: [CommandOutput]) { self.outputs = outputs }
    func run(_ request: CommandRequest) async throws -> CommandOutput {
        requests.append(request)
        return outputs.removeFirst()
    }
    func captured() -> [CommandRequest] { requests }
}

final class XcodeProjectInspectorTests: XCTestCase {
    func testFiltersSchemesByRunnableIOSAppAndPreservesSpacePathAsArgument() async throws {
        let path = "/tmp/Folder With Spaces/Quote's.xcodeproj"
        let list = #"{"project":{"schemes":["App","Library","Other"],"configurations":["Debug"]}}"#
        let app = #"[{"target":"Runner","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos iphonesimulator","DEVELOPMENT_TEAM":"TEAM1"}}]"#
        let library = #"[{"target":"Core","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.framework","SUPPORTED_PLATFORMS":"iphoneos iphonesimulator"}}]"#
        let other = #"[{"target":"Runner2","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","DEVELOPMENT_TEAM":"TEAM2"}}]"#
        let stub = InspectorCommandStub([ok(list), ok(app), ok(library), ok(other)])
        let result = try await XcodeProjectInspector(commandRunner: stub).inspect(projectURL: URL(fileURLWithPath: path), kind: .xcodeProject)
        XCTAssertEqual(result.schemes.map(\.scheme), ["App", "Other"])
        XCTAssertEqual(result.schemes[0].developmentTeam, "TEAM1")
        let requests = await stub.captured()
        XCTAssertEqual(requests[0].arguments.last, path)
        XCTAssertTrue(requests[0].arguments.contains("-project"))
    }

    func testTeamCanBeResolvedForSelectedConfiguration() async throws {
        let list = #"{"project":{"schemes":["App"],"configurations":["Debug","Release"]}}"#
        let debug = #"[{"target":"App","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","DEVELOPMENT_TEAM":"DEBUGTEAM"}}]"#
        let release = #"[{"target":"App","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos","DEVELOPMENT_TEAM":"RELEASETEAM"}}]"#
        let stub = InspectorCommandStub([ok(list), ok(debug), ok(release), ok(release)])
        let inspector = XcodeProjectInspector(commandRunner: stub)
        let result = try await inspector.inspect(projectURL: URL(fileURLWithPath: "/tmp/A.xcodeproj"), kind: .xcodeProject)
        XCTAssertEqual(result.schemes.first?.developmentTeam, "DEBUGTEAM")
        let selectedTeam = try await inspector.developmentTeam(projectURL: URL(fileURLWithPath: "/tmp/A.xcodeproj"), kind: .xcodeProject,
                                                               scheme: "App", configuration: "Release")
        XCTAssertEqual(selectedTeam, "RELEASETEAM")
    }

    func testNoEligibleSchemeReportsAction() async throws {
        let list = #"{"project":{"schemes":["Core"],"configurations":["Debug"]}}"#
        let settings = #"[{"target":"Core","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.framework","SUPPORTED_PLATFORMS":"iphoneos"}}]"#
        let inspector = XcodeProjectInspector(commandRunner: InspectorCommandStub([ok(list), ok(settings)]))
        do { _ = try await inspector.inspect(projectURL: URL(fileURLWithPath: "/tmp/X.xcodeproj"), kind: .xcodeProject); XCTFail("Expected no scheme") }
        catch { XCTAssertTrue(error.localizedDescription.contains("No scheme builds an iOS app")) }
    }

    func testMultipleAppTargetsReportNextStep() async throws {
        let list = #"{"workspace":{"schemes":["Many"],"configurations":["Debug"]}}"#
        let settings = #"[{"target":"One","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos"}},{"target":"Two","buildSettings":{"PRODUCT_TYPE":"com.apple.product-type.application","SUPPORTED_PLATFORMS":"iphoneos"}}]"#
        let inspector = XcodeProjectInspector(commandRunner: InspectorCommandStub([ok(list), ok(settings)]))
        do { _ = try await inspector.inspect(projectURL: URL(fileURLWithPath: "/tmp/X.xcworkspace"), kind: .xcodeWorkspace); XCTFail("Expected ambiguity") }
        catch { XCTAssertTrue(error.localizedDescription.contains("multiple iOS app targets")) }
    }

    private func ok(_ text: String) -> CommandOutput { CommandOutput(stdout: text, stderr: "", terminationStatus: 0) }
}
