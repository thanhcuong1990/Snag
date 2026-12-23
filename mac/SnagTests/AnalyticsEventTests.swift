import XCTest
@testable import Snag

final class AnalyticsEventTests: XCTestCase {

    private func events(
        _ url: String, _ body: Data, status: String? = "200", reveal: Bool = false
    ) -> [AnalyticsEvent] {
        let info = SnagRequestInfo(
            url: url, requestBody: body.base64EncodedString(), requestMethod: .post, statusCode: status,
            startDate: Date(timeIntervalSince1970: 1_800_000_000), endDate: status == nil ? nil : Date(timeIntervalSince1970: 1_800_000_001))
        return AnalyticsEvent.events(in: [.init(id: "r", info: info)], rules: SecretRules(), reveal: reveal)
    }

    private func text(_ events: [AnalyticsEvent]) -> [String] {
        events.map { "\($0.service)|\($0.name)|" + $0.properties.map { "\($0.name)=\($0.value)" }.joined(separator: ",") }
    }

    func testReadsTheFormatsOfCommonServices() throws {
        XCTAssertEqual(text(events("https://api2.amplitude.com/2/httpapi", Data(
            #"{"api_key":"k","events":[{"event_type":"View","time":1800000000500,"event_properties":{"id":7,"on":true}},{"event_type":"Tap"}]}"#.utf8))),
            ["Amplitude|Tap|", "Amplitude|View|id=7,on=true"])
        XCTAssertEqual(text(events("https://api.segment.io/v1/batch", Data(
            #"{"batch":[{"type":"track","event":"Add","properties":{"sku":"a"}},{"type":"screen","name":"Home"},{"type":"identify","userId":"1"}]}"#.utf8))),
            ["Segment|Add|sku=a", "Segment|screen: Home|", "Segment|identify|"])
        let mixpanel = Data(#"[{"event":"Buy","properties":{"total":12.5}}]"#.utf8).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        XCTAssertEqual(text(events("https://api.mixpanel.com/track", Data("data=\(try XCTUnwrap(mixpanel))".utf8))), ["Mixpanel|Buy|total=12.5"])
        XCTAssertEqual(text(events("https://graph.facebook.com/v19.0/1/activities", Data(
            "event=CUSTOM_APP_EVENTS&custom_events=%5B%7B%22_eventName%22%3A%22fb_view%22%2C%22fb_id%22%3A%222%22%7D%5D".utf8))), ["Meta|fb_view|fb_id=2"])
    }

    func testReadsNestedPropertiesOfAnOwnServerAndHidesSecrets() {
        let body = Data(#"{"visit_token":"v","events":[{"name":"$view","id":"1","time":1800000000.25,"properties":{"event_data":{"screen":"PDP","session_token":"abc"},"list":[1,2]}}]}"#.utf8)
        let url = "https://api.test/analytics/tracking/events"
        let found = events(url, body)
        XCTAssertEqual(text(found), ["api.test|$view|event_data.screen=PDP,event_data.session_token=••••••••,list=[1,2]"])
        XCTAssertEqual(found.first?.time.timeIntervalSince1970, 1_800_000_000.25)
        XCTAssertEqual(events(url, body, reveal: true).first?.properties[1].value, "abc")
    }

    func testReadsGzippedBodies() throws {
        // printf '{"events":[{"event_type":"Zip"}]}' | gzip -n
        let gzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAAA6tWSi1LzSspVrKKroYw40sqC1KVrJSiMguUamNrAbXBcoAhAAAA"))
        XCTAssertEqual(text(events("https://api2.amplitude.com/batch", gzip)), ["Amplitude|Zip|"])
        XCTAssertNil(Gzip.decompress(gzip.prefix(22)))
        XCTAssertNil(Gzip.decompress(Data("plain text, long enough to look at".utf8)))
    }

    func testOrdinaryRequestsAreNotEvents() {
        XCTAssertEqual(events("https://api.test/v1/cart", Data(#"{"event":"x","properties":{}}"#.utf8)), [])
        XCTAssertEqual(events("https://api.test/v1/events", Data(#"{"name":"Garden party","date":"2026-05-01"}"#.utf8)), [])
    }

    func testMarksEventsSentTwiceAndNotDelivered() {
        func body(_ times: [Double]) -> Data {
            Data(("{\"events\":[" + times.map { "{\"event_type\":\"Tap\",\"time\":\($0),\"event_properties\":{\"id\":1}}" }.joined(separator: ",") + "]}").utf8)
        }
        let url = "https://api2.amplitude.com/2/httpapi"
        XCTAssertEqual(events(url, body([1_800_000_005, 1_800_000_000, 1_800_000_000.4])).map(\.isRepeat), [false, true, false])
        XCTAssertEqual(events(url, body([1_800_000_005]), status: "ERR").map(\.failed), [true])
        XCTAssertEqual(events(url, body([1_800_000_005]), status: nil).map(\.failed), [false])
    }
}
