import XCTest
@testable import Snag

@MainActor
final class RequestTimingTests: XCTestCase {

    private func info(timing: String?) throws -> SnagRequestInfo {
        let field = timing.map { #","timing":\#($0)"# } ?? ""
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(SnagRequestInfo.self, from: Data(
            #"{"url":"https://a.test/","requestMethod":"GET","statusCode":"200","startDate":1000,"endDate":1000.2\#(field)}"#.utf8))
    }

    private func brief(_ info: SnagRequestInfo) -> [Substring] {
        RequestBrief.markdown(
            info: info, id: "r", startedAt: Date(timeIntervalSince1970: 1_000), now: Date(), app: nil, bundleId: nil, device: nil,
            rules: SecretRules()).split(separator: "\n").filter { $0.hasPrefix("- Timing") }
    }

    func testCopiesThePhasesAndSurvivesARoundTrip() throws {
        let original = try info(timing: #"""
            [{"url":"https://u:secret@a.test/old?token=abc","phases":[{"name":"dns","start":1000,"end":1000.0125},{"name":"waiting","start":1000.0125,"end":1000.0129}]},
             {"url":"https://a.test/","reusedConnection":true,"phases":[{"name":"waiting","start":1000.02,"end":1000.14},{"name":"later","start":1000.14,"end":1000.2}]}]
            """#)
        let stored = try JSONDecoder().decode(SnagRequestInfo.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(stored.timing, original.timing)
        XCTAssertEqual(brief(original), [
            "- Timing of https://u:••••••••@a.test/old?token=••••••••: DNS 12.5 ms, waiting for the server <1 ms",
            "- Timing of https://a.test/: waiting for the server 120 ms, later 60 ms (used an open connection)",
        ])
    }

    func testAnOlderSDKSendsNoTiming() throws {
        XCTAssertNil(try info(timing: nil).timing)
        XCTAssertNil(try info(timing: "null").timing)
        XCTAssertEqual(brief(try info(timing: nil)), [])
    }

    func testRefusesTimesThatCannotBeDrawn() {
        for phase in [#"{"name":"dns","start":1001,"end":1000}"#, #"{"name":"dns","start":0,"end":1e20}"#] {
            XCTAssertThrowsError(try info(timing: #"[{"phases":[\#(phase)]}]"#), phase)
        }
    }
}
