import XCTest
@testable import Snag

@MainActor
final class BulkExportTests: XCTestCase {

    private func sampleGet() -> RequestDraftData {
        RequestDraftData(
            name: "List items",
            url: "https://x.test/items?q=1",
            method: "GET",
            headers: [DraftKeyValue(key: "Accept", value: "application/json")],
            queryParams: [DraftKeyValue(key: "q", value: "1")]
        )
    }

    private func samplePost() -> RequestDraftData {
        RequestDraftData(
            name: "Create item",
            url: "https://x.test/items",
            method: "POST",
            headers: [DraftKeyValue(key: "Content-Type", value: "application/json")],
            bodyBase64: Data(#"{"name":"a"}"#.utf8).base64EncodedString(),
            bodyEncoding: .json
        )
    }

    // MARK: - HAR

    func testHARExportProducesValidJSONWithEntries() throws {
        let har = HARExporter.export([sampleGet(), samplePost()])
        let data = har.data(using: .utf8)!
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let log = root?["log"] as? [String: Any]
        let entries = log?["entries"] as? [[String: Any]]
        XCTAssertEqual(entries?.count, 2)
        let methods = entries?.compactMap { ($0["request"] as? [String: Any])?["method"] as? String }
        XCTAssertEqual(methods, ["GET", "POST"])
    }

    func testHARRoundTripThroughImporter() throws {
        let original = sampleGet()
        let har = HARExporter.export([original])
        let batch = try HARImporter.parse(.text(har), options: CurlImportOptions())
        XCTAssertEqual(batch.requests.count, 1)
        let r = batch.requests[0].draftData
        XCTAssertEqual(r.method, "GET")
        XCTAssertEqual(r.rebuildURL(), original.rebuildURL())
        XCTAssertTrue(r.headers.contains { $0.key.caseInsensitiveCompare("Accept") == .orderedSame &&
                                           $0.value == "application/json" })
    }

    // MARK: - HAR of captured requests

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func captured(
        _ url: String = "https://x.test/items?q=1", duration: TimeInterval = 0.5, type: String = "application/json",
        response: Data = Data(#"{"ok":true}"#.utf8), body: Data? = nil, error: String? = nil, status: String = "200",
        timing: [RequestTiming]? = nil
    ) -> SnagRequestInfo {
        SnagRequestInfo(
            url: url, requestHeaders: ["Authorization": "Bearer abcdef123456"], requestBody: body?.base64EncodedString(),
            requestMethod: .post, responseHeaders: ["Content-Type": type], responseData: response.base64EncodedString(),
            statusCode: status, startDate: start, endDate: start.addingTimeInterval(duration), error: error, timing: timing)
    }

    private func phase(_ name: String, _ from: Double, _ to: Double) -> RequestTiming.Phase {
        .init(name: name, start: start.addingTimeInterval(from / 1_000), end: start.addingTimeInterval(to / 1_000))
    }

    private func entries(_ infos: [SnagRequestInfo], rules: SecretRules? = nil) throws -> (text: String, entries: [[String: Any]]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).har")
        defer { try? FileManager.default.removeItem(at: url) }
        try CapturedHARExporter.write(infos.map { .init(info: $0, startedAt: start) }, to: url, rules: rules, appVersion: "1")
        let data = try Data(contentsOf: url)
        let log = try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["log"] as? [String: Any])
        return (String(decoding: data, as: UTF8.self), try XCTUnwrap(log["entries"] as? [[String: Any]]))
    }

    private func assertTimings(_ entry: [String: Any], _ expected: [String: Double], line: UInt = #line) throws {
        let parts = try XCTUnwrap(entry["timings"] as? [String: Double])
        XCTAssertEqual(Set(parts.keys), Set(expected.keys), line: line)
        for (name, value) in expected { XCTAssertEqual(parts[name] ?? .nan, value, accuracy: 0.01, name, line: line) }
        let sum = parts.filter { $0.key != "ssl" }.values.reduce(0) { $0 + max(0, $1) }
        XCTAssertEqual(entry["time"] as? Double ?? .nan, sum, accuracy: 0.01, line: line)
    }

    func testCapturedTimingAddsUpToTheDuration() throws {
        let opened = captured(timing: [.init(phases: [
            phase("queued", 0, 10), phase("dns", 10, 30), phase("connect", 30, 60), phase("tls", 60, 100),
            phase("request", 105, 110), phase("waiting", 110, 400), phase("download", 400, 500),
        ])])
        let reused = captured(timing: [.init(reusedConnection: true, phases: [phase("waiting", 0, 450), phase("download", 450, 500)])])
        let found = try entries([opened, reused, captured(), captured(timing: [.init(fromCache: true, phases: [])])]).entries
        try assertTimings(found[0], ["blocked": 15, "dns": 20, "connect": 70, "ssl": 40, "send": 5, "wait": 290, "receive": 100])
        try assertTimings(found[1], ["blocked": -1, "dns": -1, "connect": -1, "ssl": -1, "send": 0, "wait": 450, "receive": 50])
        try assertTimings(found[2], ["blocked": -1, "dns": -1, "connect": -1, "ssl": -1, "send": 0, "wait": 500, "receive": 0])
        try assertTimings(found[3], ["blocked": -1, "dns": -1, "connect": -1, "ssl": -1, "send": 0, "wait": 0, "receive": 500])
    }

    func testCapturedHARHoldsResponsesButNeitherVideoNorHiddenSecrets() throws {
        let image = Data([0x89, 0x50, 0xFF, 0x00])
        let infos = [
            captured(), captured(type: "image/png", response: image), captured(type: "video/mp4", response: image),
            captured(error: "Host not found", status: "ERR"),
        ]
        let (text, found) = try entries(infos, rules: SecretRules())
        XCTAssertFalse(text.contains("abcdef123456"))
        XCTAssertTrue(try entries(infos).text.contains("abcdef123456"))
        let responses = found.compactMap { $0["response"] as? [String: Any] }
        let contents = responses.compactMap { $0["content"] as? [String: Any] }
        XCTAssertEqual(contents[0]["text"] as? String, #"{"ok":true}"#)
        XCTAssertEqual(contents[1]["text"] as? String, image.base64EncodedString())
        XCTAssertEqual(contents[1]["encoding"] as? String, "base64")
        XCTAssertNil(contents[2]["text"])
        XCTAssertEqual(contents[2]["size"] as? Int, 4)
        // The SDK does not capture the server's reason, so the file must not make one up.
        XCTAssertEqual(responses[0]["statusText"] as? String, "")
        XCTAssertEqual(responses[3]["status"] as? Int, 0)
        XCTAssertEqual(responses[3]["_error"] as? String, "Host not found")
    }

    func testCapturedHARCanBeImportedAgain() throws {
        let binary = Data([0xFF, 0xD8, 0x00])
        let text = try entries([captured(body: Data(#"{"a":1}"#.utf8)), captured(body: binary)]).text
        let drafts = try HARImporter.parse(.text(text), options: CurlImportOptions()).requests.map(\.draftData)
        XCTAssertEqual(drafts.map(\.method), ["POST", "POST"])
        XCTAssertEqual(drafts[0].rebuildURL(), "https://x.test/items?q=1")
        XCTAssertEqual(drafts.map(\.bodyBase64), [Data(#"{"a":1}"#.utf8).base64EncodedString(), binary.base64EncodedString()])
    }

    // MARK: - Postman

    func testPostmanExportProducesValidCollectionShape() throws {
        let pm = PostmanCollectionExporter.export([sampleGet(), samplePost()])
        let data = pm.data(using: .utf8)!
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let info = root?["info"] as? [String: Any]
        XCTAssertNotNil(info?["schema"])
        let items = root?["item"] as? [[String: Any]]
        XCTAssertEqual(items?.count, 2)
        XCTAssertEqual((items?[0]["request"] as? [String: Any])?["method"] as? String, "GET")
        XCTAssertEqual((items?[1]["request"] as? [String: Any])?["method"] as? String, "POST")
    }

    func testPostmanRoundTripThroughImporter() throws {
        let original = samplePost()
        let pm = PostmanCollectionExporter.export([original])
        let batch = try PostmanCollectionImporter.parse(.text(pm), options: CurlImportOptions())
        XCTAssertEqual(batch.requests.count, 1)
        let r = batch.requests[0].draftData
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.rebuildURL(), original.rebuildURL())
        XCTAssertEqual(r.bodyEncoding, .json)
    }

    // MARK: - Format gating

    func testCurlFormatRejectsBulkExport() {
        XCTAssertThrowsError(
            try RequestExporters.exportBulk([sampleGet()], as: .curl)
        ) { e in
            XCTAssertTrue(e is ExportError)
        }
    }

    func testHARAndPostmanFormatsAdvertiseBulkSupport() {
        XCTAssertTrue(ExportFormat.har.supportsBulk)
        XCTAssertTrue(ExportFormat.postmanCollection.supportsBulk)
        XCTAssertFalse(ExportFormat.curl.supportsBulk)
    }
}
