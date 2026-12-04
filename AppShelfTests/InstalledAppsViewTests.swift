import XCTest
@testable import AppShelf

final class InstalledAppsViewTests: XCTestCase {
    private let selectedDeviceID = "fixture-device-a"
    private let otherDeviceID = "fixture-device-b"
    private let app = InstalledApp(bundleID: "example.fixture.app", displayName: "Fixture App", version: "1")

    func testInventoryStatusUsesInspectedBundleIDWithoutInstallationProvenance() {
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .current, refreshFailed: false)

        // No InstallationProvenance is supplied: inventory status uses project identity independently.
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID), .installedObserved)
        XCTAssertEqual(observation.status(for: "example.missing.app", selectedDeviceID: selectedDeviceID), .absentObserved)
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: otherDeviceID), .unknown)
    }

    func testStaleInventoryIsLabeledAsLastObservedAndMissingDataIsUnknown() {
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .stale, refreshFailed: true)

        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID), .lastObservedInstalled)
        XCTAssertEqual(observation.status(for: "example.missing.app", selectedDeviceID: selectedDeviceID), .lastObservedAbsent)
        XCTAssertEqual(observation.status(for: nil, selectedDeviceID: selectedDeviceID), .unknown)
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: otherDeviceID), .unknown)
    }

    func testFailedRecoveryRefreshLabelsRecentCachedInventoryAsLastObserved() {
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: .now,
                                                   freshness: .current, refreshFailed: true)

        XCTAssertEqual(observation.refreshed(at: .now).label, "Last observed · stale")
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID), .lastObservedInstalled)
        XCTAssertEqual(observation.status(for: "example.missing.app", selectedDeviceID: selectedDeviceID), .lastObservedAbsent)
    }

    func testFreshnessAgesPastTheCurrentWindowWithoutAnotherRefresh() {
        let observedAt = Date(timeIntervalSince1970: 1_000)
        let observation = InstalledAppsObservation(deviceID: selectedDeviceID, apps: [app], observedAt: observedAt,
                                                   freshness: .current, refreshFailed: false)

        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID,
                                          now: observedAt.addingTimeInterval(119)), .installedObserved)
        let staleAtBoundary = observedAt.addingTimeInterval(120)
        XCTAssertEqual(observation.refreshed(at: staleAtBoundary).label, "Last observed · stale")
        XCTAssertEqual(observation.status(for: app.bundleID, selectedDeviceID: selectedDeviceID,
                                          now: staleAtBoundary), .lastObservedInstalled)
    }
}
