import XCTest
@testable import AppShelf

final class ExpiryPolicyTests: XCTestCase {
    func testExpiryBoundariesAndUnknown() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(ExpiryPolicy.state(expiry: nil, now: now), .unknown)
        XCTAssertEqual(ExpiryPolicy.state(expiry: now, now: now), .expired)
        XCTAssertEqual(ExpiryPolicy.state(expiry: now.addingTimeInterval(-1), now: now), .expired)
        XCTAssertEqual(ExpiryPolicy.state(expiry: now.addingTimeInterval(1), now: now), .hoursAndMinutes(0, 0))
        XCTAssertEqual(ExpiryPolicy.state(expiry: now.addingTimeInterval(24 * 3600 - 1), now: now), .hoursAndMinutes(23, 59))
        XCTAssertEqual(ExpiryPolicy.state(expiry: now.addingTimeInterval(24 * 3600), now: now), .duration(days: 1, hours: 0))
    }
}
