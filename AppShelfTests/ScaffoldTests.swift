import XCTest
@testable import AppShelf

final class ScaffoldTests: XCTestCase {
    func testLibrarySnapshotCodableRoundTrip() throws {
        let snapshot = LibrarySnapshot()
        let data = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(LibrarySnapshot.self, from: data).schemaVersion,
                       LibrarySnapshot.currentSchemaVersion)
    }
}
