import XCTest

final class SnagUITests: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        await MainActor.run { XCUIApplication().launch() }
    }

    func testExample() {
    }
}
