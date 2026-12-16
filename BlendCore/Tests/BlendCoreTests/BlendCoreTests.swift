import XCTest
@testable import BlendCore

final class BlendCoreTests: XCTestCase {
    func testAppTitle() {
        XCTAssertEqual(appTitle(), "Blend")
    }
}
