import XCTest
@testable import Snag

@MainActor
final class RequestListTests: XCTestCase {

    // MARK: - Names

    func testMediaIsNamedByItsFileAndOtherRequestsByTheirPath() {
        let image = RequestTitle(url: "https://img.example.net/products/9ee8/OAK%20TABLE.png?w=512&h=379")
        XCTAssertEqual(image.name, "OAK TABLE.png")
        XCTAssertEqual(image.detail, "img.example.net, 2 params")

        let api = RequestTitle(url: "http://localhost:3000/v2/orders/?q=a%26b#top")
        XCTAssertEqual(api.name, "/v2/orders/")
        XCTAssertEqual(api.detail, "localhost:3000, 1 param")
    }

    func testNameSurvivesURLsThatDoNotParse() {
        XCTAssertEqual(RequestTitle(url: "https://a.example.com?token=••••1b2").name, "/")
        XCTAssertEqual(RequestTitle(url: "https://a.example.com?token=••••1b2").detail, "a.example.com, 1 param")
        XCTAssertEqual(RequestTitle(url: "https://a.example.com/100%/x").name, "/100%/x")
        XCTAssertEqual(RequestTitle(url: "").name, "/")
    }

    // MARK: - Kinds

    func testContentTypeDecidesTheKindBeforeTheExtension() {
        XCTAssertEqual(RequestKind(contentType: "application/json", url: "https://a.com/photo.png"), .api)
        XCTAssertEqual(RequestKind(contentType: "image/webp", url: "https://a.com/v1/photo"), .media)
        XCTAssertEqual(RequestKind(contentType: nil, url: "https://a.com/photo.PNG?next=/v1"), .media)
        XCTAssertEqual(RequestKind(contentType: nil, url: "https://a.com/v1.2/orders?file=a.png"), .api)
        XCTAssertEqual(RequestKind(contentType: nil, url: "https://a.com/app.js"), .asset)
        XCTAssertEqual(RequestKind(contentType: "application/vnd.apple.mpegurl", url: "https://a.com/play"), .media)
        XCTAssertEqual(RequestKind(contentType: "binary/octet-stream", url: "https://a.com/photo.jpg"), .media)
        XCTAssertEqual(RequestKind(contentType: "application/octet-stream", url: "https://a.com/v1/export"), .api)
    }

    func testKindFollowsTheResponseThatArrivesLater() {
        let packet = SnagPacket()
        packet.requestInfo = SnagRequestInfo(url: "https://a.com/v1/photo")
        XCTAssertEqual(packet.kind, .api)
        packet.requestInfo = SnagRequestInfo(url: "https://a.com/v1/photo", responseHeaders: ["Content-Type": "image/png"])
        XCTAssertEqual(packet.kind, .media)
    }

    func testErrorsIncludeRequestsWithNoResponse() {
        let now = Date()
        func isError(_ status: String?, age: TimeInterval = 1) -> Bool {
            let packet = SnagPacket()
            let start = now.addingTimeInterval(-age)
            packet.requestInfo = SnagRequestInfo(url: "https://a.com", statusCode: status, startDate: start,
                                                 endDate: status == nil ? nil : now)
            return PacketFilterCategory.errors.includes(packet, now: now)
        }
        XCTAssertTrue(isError("404"))
        XCTAssertTrue(isError("ERR"))
        XCTAssertTrue(isError(nil, age: SnagRequestInfo.responseTimeout + 1))
        XCTAssertFalse(isError(nil))
        XCTAssertFalse(isError("304"))
    }

    // MARK: - Videos

    private func media(_ id: String, _ url: String, at second: Double, type: String = "video/mp4", body: String? = nil) -> SnagPacket {
        let start = origin.addingTimeInterval(second)
        return SnagPacket(
            id: id, requestInfo: SnagRequestInfo(
                url: url, responseHeaders: ["Content-Type": type], responseData: body.map { Data($0.utf8).base64EncodedString() },
                statusCode: "200", startDate: start, endDate: start),
            project: SnagProjectModel(), device: SnagDeviceModel(), receivedAt: start)
    }

    private func names(_ rows: [RequestListRow]) -> [String] {
        rows.map { row in
            switch row {
            case .request(let packet, let isInStream): (isInStream ? "- " : "") + packet.id
            case .stream(let group, _): "\(group.id) \(group.packets.map(\.id).joined(separator: ","))"
            }
        }
    }

    /// The versions, the sound and the pieces of this video are on other servers and in other folders.
    private var video: [SnagPacket] {
        let playlist = "application/vnd.apple.mpegurl"
        return [
            media("main", "https://stream.test/abc.m3u8?token=1", at: 0, type: playlist, body: """
                #EXTM3U
                #EXT-X-MEDIA:TYPE=AUDIO,URI="https://cdn1.test/sound/list.m3u8?signature=1"
                #EXT-X-STREAM-INF:BANDWIDTH=1
                /abc/720.m3u8
                """),
            media("sound", "https://cdn1.test/sound/list.m3u8?signature=1", at: 1, type: playlist, body: "#EXTM3U\r\n#EXTINF:5,\r\n0.m4s?x=1\r\n"),
            media("list", "https://stream.test/abc/720.m3u8", at: 2, type: playlist, body: "#EXTM3U\n#EXT-X-MAP:URI=\"https://cdn2.test/i/start.mp4\"\n#EXTINF:5,\nhttps://cdn2.test/k1/0.m4s"),
            media("start", "https://cdn2.test/i/start.mp4", at: 3),
            media("piece", "https://cdn2.test/k1/0.m4s?signature=9", at: 4),
            media("sound0", "https://cdn1.test/sound/0.m4s?x=2", at: 5, type: "audio/mp4"),
        ]
    }

    func testAllRequestsOfAVideoAreOneRowWhereItsFirstRequestIs() {
        let device = SnagDeviceController()
        let packets = [media("before", "https://a.test/a.png", at: -1, type: "image/png")] + video
            + [media("after", "https://a.test/v1/cart", at: 6, type: "application/json")]
        packets.forEach { device.addPacket(newPacket: $0) }
        let stream = "https://stream.test/abc.m3u8"
        let row = "\(stream) main,sound,list,start,piece,sound0"
        XCTAssertEqual(names(RequestListRow.rows(device.packets, order: .ascending, expanded: [])), ["before", row, "after"])
        XCTAssertEqual(names(RequestListRow.rows(device.packets.reversed(), order: .descending, expanded: [])), ["after", row, "before"])
        XCTAssertEqual(names(RequestListRow.rows(Array(device.packets.suffix(3)), order: .ascending, expanded: [stream])),
                       ["\(stream) piece,sound0", "- piece", "- sound0", "after"])
    }

    func testVideosWithoutAPlaylistGroupByFolderOrFile() {
        var streams = MediaStreams()
        func stream(_ url: String, type: String? = "video/mp4") -> String? {
            streams.stream(of: SnagRequestInfo(url: url, responseHeaders: type.map { ["Content-Type": $0] }))
        }
        XCTAssertEqual(stream("https://a.test/v/7.ts?t=1", type: nil), "https://a.test/v/")
        XCTAssertEqual(stream("https://a.test/clip.mp4?range=1"), "https://a.test/clip.mp4")
        XCTAssertNil(stream("https://a.test/photo.png", type: "image/png"))
    }

    /// A playlist can be changed by a proxy or a test, so it may list itself.
    func testPlaylistsThatListEachOtherEnd() {
        var streams = MediaStreams()
        for (url, other) in [("https://a.test/1.m3u8", "2.m3u8"), ("https://a.test/2.m3u8", "1.m3u8")] {
            XCTAssertNotNil(streams.stream(of: SnagRequestInfo(
                url: url, responseData: Data("#EXTM3U\n\(other)\n".utf8).base64EncodedString())))
        }
    }

    // MARK: - Timeline

    private let origin = Date(timeIntervalSinceReferenceDate: 1_000)

    private func call(_ id: String, _ start: TimeInterval, _ end: TimeInterval?) -> RequestTimeline.Call {
        .init(id: id, start: origin.addingTimeInterval(start), end: end.map(origin.addingTimeInterval))
    }

    func testBarsShareTheScaleOfTheirGroup() throws {
        let timeline = RequestTimeline([call("b", 1, 4), call("a", 0, 2), call("later", 60, 60.25)])
        let a = try XCTUnwrap(timeline.bars["a"]), b = try XCTUnwrap(timeline.bars["b"])
        XCTAssertEqual(a.start, 0)
        XCTAssertEqual(try XCTUnwrap(a.end), 0.5, accuracy: 0.001)
        XCTAssertEqual(b.start, 0.25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(b.end), 1, accuracy: 0.001)
        // Alone and quick, so it must not look slow.
        XCTAssertEqual(try XCTUnwrap(timeline.bars["later"]?.end), 0.25, accuracy: 0.001)
    }

    func testAnOverlappingRequestKeepsTheGroupOpen() throws {
        let timeline = RequestTimeline([call("long", 0, 10), call("late", 8, 9)])
        XCTAssertEqual(try XCTUnwrap(timeline.bars["late"]).start, 0.8, accuracy: 0.001)
    }

    func testConstantTrafficStillSplitsIntoGroups() {
        let timeline = RequestTimeline((0..<60).map { call("\($0)", Double($0) * 0.5, Double($0) * 0.5 + 0.5) })
        XCTAssertGreaterThan(timeline.bars.values.filter { $0.start == 0 }.count, 1)
    }

    func testBarsStayInsideTheColumnWhenClocksDisagree() throws {
        let timeline = RequestTimeline([call("back", 2, 1), call("open", 2, nil)])
        XCTAssertEqual(timeline.bars["back"], .init(start: 0, end: 0))
        XCTAssertEqual(timeline.bars["open"], .init(start: 0, end: nil))
    }

    // MARK: - Columns

    func testNarrowListsDropColumnsInOrder() {
        let narrow = PacketColumns(width: 420), middle = PacketColumns(width: 520), wide = PacketColumns(width: 900)
        XCTAssertEqual([narrow.showsSize, narrow.showsTiming, narrow.showsTime], [false, false, false])
        XCTAssertEqual([middle.showsSize, middle.showsTiming, middle.showsTime], [true, false, false])
        XCTAssertEqual([wide.showsSize, wide.showsTiming, wide.showsTime], [true, true, true])
    }

    /// The editors in other windows need the arrows to move their caret.
    func testArrowKeysMoveTheSelectionOnlyInTheWindowOfTheList() throws {
        let list = NSWindow(contentViewController: PacketsViewController())
        let editor = NSWindow(contentViewController: NSViewController(view: NSView()))
        list.contentViewController?.viewDidAppear()
        defer { list.contentViewController?.viewDidDisappear() }
        var moves = 0
        let observer = NotificationCenter.default.addObserver(forName: .navigatePacketDown, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { moves += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        func pressDown(in window: NSWindow) throws {
            NSApp.postEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
                isARepeat: false, keyCode: 125)), atStart: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            while let event = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
        try pressDown(in: editor)
        XCTAssertEqual(moves, 0)
        try pressDown(in: list)
        XCTAssertEqual(moves, 1)
    }
}

private extension NSViewController {
    convenience init(view: NSView) {
        self.init()
        self.view = view
    }
}
