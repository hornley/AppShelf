import XCTest
@testable import AppShelf

final class OperationErrorTests: XCTestCase {
    func testEveryFailureCategoryHasFriendlyMessageAndNextStepWithoutRawOutput() {
        let fixtures: [(OperationError, OperationFailureCategory)] = [
            (.projectNotTrusted, .projectTrust), (.projectUnavailable, .projectUnavailable),
            (.deviceUnavailable, .deviceUnavailable), (.deviceLocked, .deviceLocked),
            (.buildFailed("synthetic compiler output"), .build), (.signingFailed("synthetic signer output"), .signing),
            (.installFailed("synthetic install output"), .install), (.launchFailed("synthetic launch output"), .launch),
            (.identityMismatch, .identity), (.artifactMismatch, .identity), (.xcodeUnavailable, .xcodeUnavailable),
            (.persistenceFailed("synthetic write output"), .persistence),
            (.inventoryFailed("synthetic query output"), .inventory), (.removalFailed("synthetic remove output"), .removal)
        ]
        for (failure, expectedCategory) in fixtures {
            XCTAssertEqual(failure.category, expectedCategory)
            XCTAssertFalse(failure.userMessage.isEmpty)
            XCTAssertFalse(failure.nextStep.isEmpty)
            XCTAssertFalse(failure.localizedDescription.contains("synthetic"))
        }
        XCTAssertTrue(OperationError.xcodeUnavailable.nextStep.contains("xcode-select"))
        XCTAssertTrue(OperationError.deviceUnavailable.nextStep.contains("Reconnect"))
    }

    func testOnlyExplicitAppleFreeAccountAppLimitEnablesBuildOrRenewRecovery() {
        let appleLimit = OperationError.installFailed("Maximum number of apps for free development has been reached")
        XCTAssertEqual(appleLimit.category, .freeAccountAppLimit)
        XCTAssertTrue(appleLimit.canStartInstalledAppRecovery(for: .buildAndInstall))
        XCTAssertTrue(appleLimit.canStartInstalledAppRecovery(for: .renewAndInstall))
        XCTAssertFalse(appleLimit.canStartInstalledAppRecovery(for: .launch))
        XCTAssertTrue(appleLimit.localizedDescription.contains("free-account app limit"))
        XCTAssertFalse(appleLimit.localizedDescription.contains("Maximum number"))

        let generalSigningFailure = OperationError.signingFailed("free provisioning profile could not be created")
        let signingLimit = OperationError.signingFailed("Maximum number of apps for free development has been reached")
        let genericLimitWording = OperationError.installFailed("Maximum number of provisioning profiles reached")
        XCTAssertEqual(generalSigningFailure.category, .signing)
        XCTAssertEqual(signingLimit.category, .freeAccountAppLimit)
        XCTAssertTrue(signingLimit.canStartInstalledAppRecovery(for: .buildAndInstall))
        XCTAssertEqual(genericLimitWording.category, .install)
        XCTAssertFalse(generalSigningFailure.canStartInstalledAppRecovery(for: .buildAndInstall))
        XCTAssertFalse(genericLimitWording.canStartInstalledAppRecovery(for: .renewAndInstall))
    }

    func testProcessFailurePreservesExplicitFreeAccountAppLimitSemantics() {
        let output = CommandOutput(stdout: "", stderr: "Maximum number of apps for free development has been reached", terminationStatus: 65)
        let failure = OperationError.processFailure(category: .build, logCategory: .build,
            diagnostic: output.stderr, output: output, summary: .xcodebuild)
        XCTAssertEqual(failure.category, .freeAccountAppLimit)
        XCTAssertEqual(failure.failureLogCategory, .freeAccountAppLimit)
        XCTAssertTrue(failure.canStartInstalledAppRecovery(for: .buildAndInstall))
        XCTAssertTrue(failure.canStartInstalledAppRecovery(for: .renewAndInstall))
        XCTAssertTrue(failure.localizedDescription.contains("free-account app limit"))
        XCTAssertTrue(failure.nextStep.contains("Review the iPhone’s installed apps"))

        let incidentalInventory = OperationError.processFailure(category: .inventory, logCategory: .inventory,
            diagnostic: output.stderr, output: output, summary: .devicectlDeviceInfoApps)
        XCTAssertEqual(incidentalInventory.category, .inventory)
        XCTAssertEqual(incidentalInventory.failureLogCategory, .inventory)
        XCTAssertFalse(incidentalInventory.canStartInstalledAppRecovery(for: .buildAndInstall))
    }

    func testAbsentDiagnosticsAreRepresentedWithoutAddingDetailsToAlert() {
        let failure = OperationError.deviceUnavailable
        XCTAssertNil(failure.diagnostic)
        XCTAssertFalse(failure.localizedDescription.contains("nil"))
        XCTAssertEqual(OperationError.buildFailed("").diagnostic, nil)
        XCTAssertEqual(OperationError.buildFailed("fixture output").diagnostic, "fixture output")
    }

    func testFailureLogCategoriesPreserveOperationErrorMeaning() {
        XCTAssertEqual(OperationError.inventoryFailed("runner failed").failureLogCategory, .inventory)
        XCTAssertEqual(OperationError.removalFailed("runner failed").failureLogCategory, .removal)
        XCTAssertEqual(OperationError.signingFailed("signing failed").failureLogCategory, .signing)
        XCTAssertEqual(OperationError.installFailed("install failed").failureLogCategory, .install)
        XCTAssertEqual(XcodeProjectInspectionError.noEligibleScheme().failureLogCategory, .projectInspection)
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

    func testProfileGuidanceSurvivesWhileActualPlistPayloadIsRedacted() {
        let diagnostic = "Provisioning profile could not be found\nUseful signing guidance\n<plist>\nPROFILE-PAYLOAD-DO-NOT-KEEP\n</plist>"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertTrue(result.contains("Provisioning profile could not be found"))
        XCTAssertTrue(result.contains("Useful signing guidance"))
        XCTAssertTrue(result.contains("[redacted sensitive block]"))
        XCTAssertFalse(result.contains("PROFILE-PAYLOAD-DO-NOT-KEEP"))
    }

    func testPlainTextProvisioningProfileDataIsRedactedWithoutErasingGuidance() {
        let diagnostic = "embedded.mobileprovision: PROFILE-DATA\nProvisioning profile UUID: SECRET\nProvisioning profile could not be found"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("PROFILE-DATA"))
        XCTAssertFalse(result.contains("Provisioning profile UUID: SECRET"))
        XCTAssertTrue(result.contains("[redacted sensitive diagnostic]"))
        XCTAssertTrue(result.contains("Provisioning profile could not be found"))
    }

    func testErrorLogKeepsDiagnosticLocallyAndRedactsItWhileAlertStaysFriendly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let failure = OperationError.installFailed("synthetic install failed\nAPI_TOKEN=fixture-secret")
        let path = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .installing, error: failure)
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("The app could not be installed."))
        XCTAssertTrue(contents.contains("synthetic install failed"))
        XCTAssertTrue(contents.contains("redacted credential-bearing diagnostic"))
        XCTAssertFalse(contents.contains("fixture-secret"))
        XCTAssertFalse(failure.localizedDescription.contains("synthetic install failed"))
    }

    func testErrorWithoutRawDiagnosticStillProducesFriendlyLocalLog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = try FailureLogStore(directoryURL: directory).save(operationID: UUID(), stage: .validating, error: .deviceUnavailable)
        let contents = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(contents.contains("The selected iPhone is unavailable."))
        XCTAssertFalse(contents.contains("stderr (tail)"))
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

    func testCredentialValueLineIsRedactedWithoutSwallowingLaterQuotedGuidance() {
        let diagnostic = "PASSWORD:\nopaque-password-937\n\"Review the signing settings\""
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("opaque-password-937"))
        XCTAssertTrue(result.contains("Review the signing settings"))
    }

    func testEmptyCredentialHeadersReplacePendingCredentialOrProfileValue() {
        for (diagnostic, secret) in [("PASSWORD:\nAPI_TOKEN:\nopaque-937", "opaque-937"),
                                     ("Provisioning profile UUID:\nPASSWORD:\nopaque-937", "opaque-937"),
                                     ("PASSWORD:\nPRIVATE_KEY:\nopaque-secret", "opaque-secret"),
                                     ("Provisioning profile UUID:\nPrivateKey=\nopaque-secret", "opaque-secret")] {
            let result = FailureLogStore.redact(diagnostic)
            XCTAssertFalse(result.contains(secret))
        }
    }

    func testEmptyPrivateKeyHeadersSuppressFollowingValue() {
        for (header, value) in [("PRIVATE KEY:", "private-key-space-937"),
                                ("PrivateKey=", "private-key-camel-937"),
                                ("PRIVATE_KEY:", "private-key-underscore-937")] {
            let result = FailureLogStore.redact("\(header)\n\(value)\nUseful failure guidance")
            XCTAssertFalse(result.contains(value), "Unexpected private key value for header: \(header)")
            XCTAssertTrue(result.contains("Useful failure guidance"))
        }
    }

    func testPendingCredentialDoesNotConsumeEnvironmentBlockHeader() {
        let diagnostic = "PASSWORD:\nEnvironment Variables:\nSESSION_VALUE=opaque-secret\nEnd Environment Variables\nUseful failure guidance"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("opaque-secret"))
        XCTAssertTrue(result.contains("[redacted environment block]"))
        XCTAssertTrue(result.contains("Useful failure guidance"))
    }

    func testPendingCredentialDoesNotConsumePlistBlockHeader() {
        let diagnostic = "PASSWORD:\n<plist>\nPROFILE-PAYLOAD-SECRET\n</plist>\nUseful failure guidance"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("PROFILE-PAYLOAD-SECRET"))
        XCTAssertTrue(result.contains("[redacted sensitive block]"))
        XCTAssertTrue(result.contains("Useful failure guidance"))
    }

    func testPendingProfileDoesNotConsumeEnvironmentBlockHeader() {
        let diagnostic = "Provisioning profile UUID:\nEnvironment Variables:\nSESSION_VALUE=opaque-secret\nEnd Environment Variables\nUseful failure guidance"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("opaque-secret"))
        XCTAssertTrue(result.contains("[redacted environment block]"))
        XCTAssertTrue(result.contains("Useful failure guidance"))
    }

    func testMultilineProfileMarkersRedactContinuationAndKeepGuidance() {
        let diagnostic = "Provisioning profile UUID:\nUUID-SECRET-937\nembedded.mobileprovision:\nPROFILE-CONTENT-SECRET\nReview the signing settings"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("UUID-SECRET-937"))
        XCTAssertFalse(result.contains("PROFILE-CONTENT-SECRET"))
        XCTAssertTrue(result.contains("Review the signing settings"))
        XCTAssertEqual(result.components(separatedBy: "[redacted sensitive diagnostic]").count - 1, 4)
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

    func testEnvironmentRedactionContinuesAcrossBlankLinesUntilExplicitTerminator() {
        let diagnostic = "Environment Variables:\nAPI_SECRET=FIRST-ENV-SECRET\n\nNEXT_SECRET=SECOND-ENV-SECRET\nEnd Environment Variables\nUseful error after environment details"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("FIRST-ENV-SECRET"))
        XCTAssertFalse(result.contains("SECOND-ENV-SECRET"))
        XCTAssertTrue(result.contains("Useful error after environment details"))
    }

    func testEnvironmentTerminatorMustBeAWholeLine() {
        let diagnostic = "Environment Variables:\nMESSAGE=send envelope\nLATER_SECRET=DO-NOT-KEEP\n  End Environment Variables  \nUseful failure guidance"
        let result = FailureLogStore.redact(diagnostic)
        XCTAssertFalse(result.contains("DO-NOT-KEEP"))
        XCTAssertTrue(result.contains("Useful failure guidance"))
    }
}
