import XCTest
@testable import AppShelf

final class ProvenancePolicyTests: XCTestCase {
    private let record = InstallationProvenance(deviceID: "device", bundleID: "app", artifactSHA256: "digest",
                                                embeddedProfileExpiry: nil, installedAt: Date(timeIntervalSince1970: 1),
                                                lastObservedAt: Date(timeIntervalSince1970: 2))

    func testNoProvenanceAndConflictingObservation() {
        guard case .none = ProvenancePolicy.state(record: nil, selectedDeviceID: "device", observedDeviceID: "device", observationIsCurrent: true) else {
            return XCTFail("missing record must have no provenance")
        }
        guard case .uncertain = ProvenancePolicy.state(record: record, selectedDeviceID: "device", observedDeviceID: "other", observationIsCurrent: true) else {
            return XCTFail("conflicting device must invalidate certainty")
        }
        guard case .uncertain = ProvenancePolicy.state(record: record, selectedDeviceID: "device", observedDeviceID: nil, observationIsCurrent: false) else {
            return XCTFail("missing observation must invalidate certainty")
        }
    }

    func testMatchingObservationIsExplicitlyOnlyLastAppShelfInstall() {
        guard case let .lastAppShelfInstallation(actual, caveat) = ProvenancePolicy.state(
            record: record, selectedDeviceID: "device", observedDeviceID: "device", observationIsCurrent: true) else {
            return XCTFail("expected last AppShelf installation")
        }
        XCTAssertEqual(actual.artifactSHA256, "digest")
        XCTAssertTrue(caveat.contains("same-ID external replacement"))
    }

    func testDelayedAppsFromPreviousDeviceCannotBeAttributedToCurrentSelection() throws {
        var state = InstalledAppsObservationState()
        let requestA = state.begin(deviceID: "device-A")
        let requestB = state.begin(deviceID: "device-B")

        // A's response arrives after the user has selected B and its request has started.
        state.complete(requestID: requestA, deviceID: "device-A", selectedDeviceID: "device-B",
                       apps: [DeviceApp(bundleID: "app-from-A", version: "1")], observedAt: Date())
        XCTAssertNil(state.observation)

        state.complete(requestID: requestB, deviceID: "device-B", selectedDeviceID: "device-B",
                       apps: [DeviceApp(bundleID: "app-from-B", version: "1")], observedAt: Date())
        let observation = try XCTUnwrap(state.observation)
        XCTAssertEqual(observation.deviceID, "device-B")
        XCTAssertEqual(observation.apps.map(\.bundleID), ["app-from-B"])
        guard case .uncertain = ProvenancePolicy.state(record: record, selectedDeviceID: "device-B",
                                                       observedDeviceID: observation.deviceID, observationIsCurrent: true) else {
            return XCTFail("a B observation must not authenticate an installation recorded on A")
        }
    }

    func testInFlightAppsResponseCannotRepopulateObservationDuringDeviceRefresh() {
        var state = InstalledAppsObservationState()
        let request = state.begin(deviceID: "device-A")

        // Manual Refresh or wake invalidates the request before device discovery awaits.
        state.invalidate()
        state.complete(requestID: request, deviceID: "device-A", selectedDeviceID: "device-A",
                       apps: [DeviceApp(bundleID: "old-apps", version: "1")], observedAt: Date())

        XCTAssertNil(state.observation)
    }

    func testMatchingCurrentInstalledAppsObservationSupportsRecordedInstallation() throws {
        let now = Date()
        var state = InstalledAppsObservationState()
        let request = state.begin(deviceID: record.deviceID)
        state.complete(requestID: request, deviceID: record.deviceID, selectedDeviceID: record.deviceID,
                       apps: [DeviceApp(bundleID: record.bundleID, version: "1")], observedAt: now)

        let observation = try XCTUnwrap(state.observation)
        guard case let .lastAppShelfInstallation(actual, caveat) = observation.provenanceState(
            record: record, selectedDeviceID: record.deviceID, now: now) else {
            return XCTFail("a current installed-app query for the recorded device and bundle should retain provenance")
        }
        XCTAssertEqual(actual.deviceID, record.deviceID)
        XCTAssertTrue(caveat.contains("same-ID external replacement"))
    }
}
