import XCTest
@testable import Snag

final class SnagMockRuleTests: XCTestCase {

    private func rule(_ url: String, method: String? = nil, id: String = "1") -> SnagMockRule {
        SnagMockRule(id: id, method: method, url: url, statusCode: 500, headers: [:], body: Data(), delayMs: 0)
    }

    /// The Android SDK runs the same cases, so one rule matches alike on both platforms.
    func testURLMatching() {
        let cases: [(pattern: String, url: String, matches: Bool)] = [
            ("https://a.test/cart", "https://a.test/cart", true),
            ("https://a.test/cart", "https://A.test/cart?page=2#top", true),
            ("https://a.test/cart", "https://a.test/cart/1", false),
            ("https://a.test/cart?page=1", "https://a.test/cart?page=1", true),
            ("https://a.test/cart?page=1", "https://a.test/cart?page=2", false),
            ("https://a.test/cart?*page=2", "https://a.test/cart?size=5&page=2", true),
            ("*/orders/*/items", "https://a.test/v1/orders/42/items", true),
            ("*/orders/*/items", "https://a.test/v1/orders/42/items/7", false),
            ("*/ab*ab", "https://a.test/abxabab", true),
            ("*", "https://a.test/", true),
            ("https://a.test/a.b", "https://a.test/aXb", false),
        ]
        for item in cases {
            XCTAssertEqual(rule(item.pattern).matches(method: "GET", url: item.url), item.matches, "\(item)")
        }
    }

    func testMethodMatching() {
        XCTAssertTrue(rule("*", method: "POST").matches(method: "post", url: "https://a.test/"))
        XCTAssertFalse(rule("*", method: "POST").matches(method: "GET", url: "https://a.test/"))
    }

    func testRulesLeaveWithTheAppThatSetThem() {
        let table = SnagMockTable()
        let first = NSObject(), second = NSObject()
        table.set([rule("*/one", id: "a")], from: ObjectIdentifier(first))
        table.set([rule("*/two", id: "b")], from: ObjectIdentifier(second))
        table.removeAll(from: ObjectIdentifier(first))
        XCTAssertNil(table.rule(method: "GET", url: "https://a.test/one"))
        XCTAssertEqual(table.rule(method: "GET", url: "https://a.test/two")?.id, "b")
    }
}
