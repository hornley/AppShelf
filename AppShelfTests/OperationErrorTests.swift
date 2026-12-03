import XCTest
@testable import AppShelf

final class OperationErrorTests: XCTestCase {
    func testMissingXcodeSigningLockedDisconnectedAndAccountLimitGuidance() {
        XCTAssertTrue(OperationError.xcodeUnavailable.localizedDescription.contains("xcode-select"))
        XCTAssertTrue(OperationError.signingFailed("bad profile").localizedDescription.contains("signing settings"))
        XCTAssertTrue(OperationError.installFailed("device locked").localizedDescription.contains("Unlock"))
        XCTAssertTrue(OperationError.deviceUnavailable.localizedDescription.contains("disconnected"))
        let limit = OperationError.installFailed("Maximum number of free provisioning profiles has been reached")
            .localizedDescription
        XCTAssertTrue(limit.contains("Keep all installed apps"))
        XCTAssertTrue(limit.contains("remove nothing"))
    }

    func testFailureLogKeepsActionableDiagnosticsButRedactsSecretsAndProfileData() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = FailureLogStore(directoryURL: directory)
        let path = try store.save(operationID: UUID(), stage: .building,
            message: "API_TOKEN=abc123\nCode signing failed during the app target.\nReview project signing settings.",
            commandOutput: CommandOutput(stdout: "", stderr: "build error\n<plist>secret profile</plist>", terminationStatus: 65))
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("Code signing failed during the app target"))
        XCTAssertTrue(contents.contains("Review project signing settings"))
        XCTAssertTrue(contents.contains("build error"))
        XCTAssertTrue(contents.contains("redacted"))
        XCTAssertFalse(contents.contains("abc123"))
        XCTAssertFalse(contents.contains("secret profile"))
    }

    func testFailureLogRedactsAllCredentialValuesBearerHeadersAndMultilineBlocks() {
        let privateKey = "PRIVATE-KEY-BODY-DO-NOT-KEEP"
        let profileData = "PROFILE-DATA-BODY-DO-NOT-KEEP"
        let diagnostic = """
        API_TOKEN=TOKEN-ONE API_KEY=KEY-TWO PASSWORD=PASS-THREE see signing setting
        Authorization: Bearer AUTH-BEARER-VALUE
        Bearer LOOSE-BEARER-VALUE
        -----BEGIN PRIVATE KEY-----
        \(privateKey)
        -----END PRIVATE KEY-----
        <plist version="1.0"><dict>
        <key>ProvisionedDevices</key><array><data>
        \(profileData)
        </data></array></dict></plist>
        useful tail detail
        """
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("see signing setting"))
        XCTAssertTrue(result.contains("useful tail detail"))
        for secret in ["TOKEN-ONE", "KEY-TWO", "PASS-THREE", "AUTH-BEARER-VALUE", "LOOSE-BEARER-VALUE", privateKey, profileData] {
            XCTAssertFalse(result.contains(secret), "Unexpected secret in log: \(secret)")
        }
        XCTAssertLessThanOrEqual(result.utf8.count, 160_000)
    }

    func testEveryOutputPathIsCappedAfterRedaction() {
        let sensitiveLine = "API_TOKEN=\(String(repeating: "S", count: 5_000))"
        let result = FailureLogStore.redact(sensitiveLine)
        XCTAssertLessThanOrEqual(result.utf8.count, 2_000)
        XCTAssertFalse(result.contains(String(repeating: "S", count: 100)))
        XCTAssertTrue(result.contains("redacted credential"))
    }

    func testEscapedJSONCredentialsRedactEntireLine() {
        let diagnostic = #"{"password":"prefix\"SECRET-SUFFIX"}"#
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("prefix"))
        XCTAssertFalse(result.contains("SECRET-SUFFIX"))
        XCTAssertTrue(result.contains("redacted credential-bearing diagnostic"))
    }

    func testMultiMegabyteCredentialLineIsRedactedAndCapped() {
        let diagnostic = String(repeating: "x", count: 1_000_000) + " password=" + String(repeating: "S", count: 1_000_000)
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertEqual(result, "[redacted credential-bearing diagnostic]")
    }

    func testMultilineQuotedCredentialSuppressesContinuationUntilClosingQuote() {
        let diagnostic = "PASSWORD=\"first\nopaque-value-937\"\nUseful failure guidance"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("first"))
        XCTAssertFalse(result.contains("opaque-value-937"))
        XCTAssertTrue(result.contains("Useful failure guidance"))
        XCTAssertFalse(FailureLogStore.redact("PASSWORD=\"first\nopaque-value-937").contains("opaque-value-937"))
    }

    func testJSONQuotedValueStartingOnNextLineIsSuppressed() {
        let diagnostic = "\"password\":\n\"opaque-937\"\nUseful failure guidance"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("opaque-937"))
        XCTAssertTrue(result.contains("Useful failure guidance"))
    }

    func testOutputLimitIsMeasuredInUTF8BytesWithoutSplittingCharacters() {
        let diagnostic = Array(repeating: String(repeating: "🙂", count: 2_000), count: 80).joined(separator: "\n")
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertLessThanOrEqual(result.utf8.count, 160_000)
        XCTAssertFalse(result.unicodeScalars.contains { (0xDC00...0xDFFF).contains($0.value) })
    }

    func testQuotedJSONCredentialsAndEnvironmentBlocksAreRemoved() {
        let diagnostic = """
        {"api token": "QUOTED-MULTI-WORD-SECRET", "Authorization": "Bearer JSON-BEARER-SECRET"}
        "access_token": "JSON-TOKEN-SECRET"
        Environment Variables:
        API_SECRET=ENV-BLOCK-SECRET
        NEXT_VALUE=ENV-SECOND-SECRET
        End Environment Variables

        Useful error after environment details
        """
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertTrue(result.contains("Useful error after environment details"))
        for secret in ["QUOTED-MULTI-WORD-SECRET", "JSON-BEARER-SECRET", "JSON-TOKEN-SECRET", "ENV-BLOCK-SECRET", "ENV-SECOND-SECRET"] {
            XCTAssertFalse(result.contains(secret), "Unexpected secret in log: \(secret)")
        }
    }
}
