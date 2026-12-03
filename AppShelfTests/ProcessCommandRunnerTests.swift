import Foundation
import XCTest
@testable import AppShelf

final class ProcessCommandRunnerTests: XCTestCase {
    func testArgumentsRemainSeparateAndBothPipesAreDrained() async throws {
        let runner = ProcessCommandRunner(maximumCapturedBytes: 4096)
        let output = try await runner.run(CommandRequest(executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s|%s", "path with spaces", "quote'\"here"], workingDirectory: FileManager.default.temporaryDirectory))
        XCTAssertEqual(output.stdout, "path with spaces|quote'\"here")
        XCTAssertEqual(output.terminationStatus, 0)
    }

    func testCapturedOutputIsBoundedWhileProcessCompletes() async throws {
        let runner = ProcessCommandRunner(maximumCapturedBytes: 32)
        let output = try await runner.run(CommandRequest(executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: [String(repeating: "x", count: 100_000) + "IMPORTANT-TAIL"], workingDirectory: FileManager.default.temporaryDirectory))
        XCTAssertTrue(output.stdout.contains("omitted because output exceeded"))
        XCTAssertFalse(output.stdout.contains("IMPORTANT-TAIL"))
        XCTAssertEqual(output.terminationStatus, 0)
    }

    func testCancellationTerminatesProcess() async throws {
        let task = Task {
            try await ProcessCommandRunner().run(CommandRequest(executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["10"], workingDirectory: FileManager.default.temporaryDirectory))
        }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
    }
}
