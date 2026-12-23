import XCTest
@testable import Snag

final class StoryTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func frame(_ id: Int, at seconds: Double) -> FlowStory.Frame {
        FlowStory.Frame(id: id, takenAt: start.addingTimeInterval(seconds), image: Data([UInt8(id)]))
    }

    private func call(_ id: String, _ url: String, at seconds: Double, status: String? = "200", method: RequestMethod = .get, body: String? = nil) -> RunComparison.Call {
        RunComparison.Call(id: id, info: SnagRequestInfo(
            url: url, requestHeaders: ["Content-Type": "application/json"], requestBody: body.map { Data($0.utf8).base64EncodedString() },
            requestMethod: method, responseHeaders: ["Content-Type": "application/json"], statusCode: status,
            startDate: start.addingTimeInterval(seconds), endDate: status == nil ? nil : start.addingTimeInterval(seconds + 0.12)))
    }

    private func story(_ frames: [FlowStory.Frame], _ calls: [RunComparison.Call]) -> FlowStory {
        FlowStory(app: "A <b>", device: "Phone", startedAt: start, frames: frames, calls: calls, rules: SecretRules())
    }

    func testPutsEachRequestBesideTheScreenThatWasOpen() {
        let made = story([frame(1, at: 1), frame(2, at: 10), frame(3, at: 20)], [
            call("early", "https://a.test/config", at: 0), call("late", "https://a.test/pay", at: 25, status: "500"),
            call("one", "https://a.test/items?page=2", at: 9.9), call("two", "https://a.test/cart", at: 10),
        ])
        XCTAssertEqual(made.scenes.map { $0.items.map(\.requestId) }, [["early", "one"], ["two"], ["late"]])
        XCTAssertEqual(made.scenes[0].items[1].title, "GET /items?page=2")
        XCTAssertEqual(made.scenes[0].items[1].detail, "200, 120 ms")
        XCTAssertEqual(made.scenes.map(\.duration), [9, 10, nil])
        XCTAssertEqual([made.requests, made.failures], [4, 1])
    }

    func testLeavesOutMomentsOfAScrollButNotTheirRequests() {
        let frames = [frame(1, at: 0), frame(2, at: 3), frame(3, at: 4), frame(4, at: 5), frame(5, at: 6), frame(6, at: 9)]
        let made = story(frames, [call("a", "https://a.test/a", at: 5.5)])
        XCTAssertEqual(made.scenes.map(\.frame.id), [1, 4, 5, 6])
        XCTAssertEqual(made.scenes.map(\.id), [1, 2, 3, 4])
        XCTAssertEqual(made.scenes[1].items.map(\.requestId), ["a"])
        XCTAssertEqual(story([], [call("a", "https://a.test/a", at: 1)]).scenes.count, 0)
    }

    func testShowsEventsInsteadOfTheRequestThatCarriedThem() {
        let body = #"{"events": [{"event_type": "Viewed Cart", "event_properties": {"n": 1}}]}"#
        let sent = story([frame(1, at: 0)], [call("e", "https://api2.amplitude.com/2/httpapi", at: 1, method: .post, body: body)])
        XCTAssertEqual(sent.scenes[0].items.map(\.title), ["Viewed Cart"])
        let failed = story([frame(1, at: 0)], [call("e", "https://api2.amplitude.com/2/httpapi", at: 1, status: "500", method: .post, body: body)])
        XCTAssertEqual(Set(failed.scenes[0].items.map(\.kind)), [.event, .request])
    }

    func testExportsHideSecretsAndEscapeText() {
        let made = story([frame(1, at: 0)], [call("a", "https://a.test/<script>?access_token=s3cr3tvalue&q=`x`", at: 1)])
        for text in [made.markdown, made.html(inlinesPictures: true)] { XCTAssertFalse(text.contains("s3cr3tvalue"), text) }
        XCTAssertFalse(made.html(inlinesPictures: false).contains("<script>"))
        XCTAssertTrue(made.html(inlinesPictures: false).contains("A &lt;b&gt;"))
        XCTAssertTrue(made.html(inlinesPictures: false).contains("src=\"screens/001.jpg\""))
        XCTAssertTrue(made.html(inlinesPictures: true).contains("src=\"data:image/jpeg;base64,AQ==\""))
        XCTAssertEqual(made.files.map(\.path), ["story.html", "story.md", "screens/001.jpg"])
    }

    @MainActor
    func testRecordsOnlyFromTheChosenAppWhileRecording() throws {
        let recorder = StoryRecorder { _, _ in }
        let device = SnagDeviceController()
        device.clientKey = "one"
        XCTAssertThrowsError(try recorder.start(device, app: "A")) { XCTAssertEqual($0 as? StoryRecorder.Problem, .notConnected) }
        device.setConnected(true)
        XCTAssertThrowsError(try recorder.start(device, app: "A")) { XCTAssertEqual($0 as? StoryRecorder.Problem, .unsupported) }

        let hello = SnagPacket()
        hello.control = SnagControl(type: "hello", appInfo: SnagAppInfo(supportsScreenshots: true))
        device.clientKey = nil
        device.addPacket(newPacket: hello)
        device.clientKey = "one"
        func taken(_ hash: String) -> ScreenshotMessage { ScreenshotMessage(status: "taken", image: Data([1]), hash: hash, takenAt: 1) }
        recorder.receive(taken("x"), from: "one")
        try recorder.start(device, app: "A")
        recorder.receive(taken("a"), from: "two")
        recorder.receive(taken("a"), from: "one")
        recorder.receive(taken("a"), from: "one")
        recorder.receive(ScreenshotMessage(status: "secure"), from: "one")
        XCTAssertNotNil(recorder.note)
        recorder.receive(taken("b"), from: "one")
        XCTAssertNil(recorder.note)
        XCTAssertEqual(recorder.frames.count, 2)
        recorder.noteSilence(now: Date().addingTimeInterval(2))
        XCTAssertNil(recorder.note)
        recorder.noteSilence(now: Date().addingTimeInterval(StoryRecorder.silenceLimit + 1))
        XCTAssertNotNil(recorder.note)
        recorder.receive(ScreenshotMessage(status: "unchanged"), from: "one")
        XCTAssertNil(recorder.note)
        device.setConnected(false)
        recorder.noteSilence()
        XCTAssertNotNil(recorder.note)
        device.setConnected(true)
        recorder.stop()
        recorder.receive(taken("c"), from: "one")
        XCTAssertEqual(recorder.frames.count, 2)
        XCTAssertThrowsError(try recorder.start(device, app: "A")) { XCTAssertEqual($0 as? StoryRecorder.Problem, .unsaved) }
        try recorder.start(device, app: "A", replacesUnsaved: true)
        (0..<StoryRecorder.maxFrames + 5).forEach { recorder.receive(taken("\($0)"), from: "one") }
        XCTAssertEqual(recorder.phase, .finished)
        XCTAssertEqual(recorder.frames.count, StoryRecorder.maxFrames)
    }
}
