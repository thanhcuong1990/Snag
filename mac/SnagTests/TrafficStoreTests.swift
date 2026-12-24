import XCTest
@testable import Snag

final class TrafficStoreTests: XCTestCase {

    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("traffic.sqlite") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("snag-history-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func store(_ limits: TrafficStore.Limits = .init(maxAge: 86_400)) -> TrafficStore {
        TrafficStore(url: file, limits: limits) { if let error = $0 { XCTFail("\(error)") } }
    }

    private func record(
        _ id: String, app: String = "com.a", at date: Date = Date(), status: String? = "200", body: String = "hello"
    ) -> TrafficRecord {
        TrafficRecord(
            id: id, clientKey: "device|\(app)", receivedAt: date,
            source: .init(projectName: "App", bundleId: app, deviceId: "device", deviceName: "Phone"),
            appIcon: "icon-\(app)",
            info: SnagRequestInfo(
                url: "https://api.test/\(id)", requestHeaders: ["Authorization": "Bearer marker-\(id)"], requestMethod: .get,
                responseData: Data(body.utf8).base64EncodedString(), statusCode: status, startDate: date, endDate: date))
    }

    func testRequestsSurviveAReopenWithTheirFirstArrivalTime() async throws {
        let first = Date(timeIntervalSinceNow: -60)
        let writer = store()
        writer.record(record("1", at: first, status: nil))
        writer.record(record("1", at: Date(), status: "100"))
        writer.flushNow()
        writer.record(record("1", at: Date(), status: "404"))
        writer.flushNow()

        let loaded = try await store().load()
        let kept = try XCTUnwrap(loaded.first)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(kept.info.statusCode, "404")
        XCTAssertEqual(kept.receivedAt.timeIntervalSince(first), 0, accuracy: 0.001)
        XCTAssertEqual(kept.appIcon, "icon-com.a")
        XCTAssertEqual(kept.source.deviceName, "Phone")
        XCTAssertEqual(try XCTUnwrap(kept.info.startDate).timeIntervalSince(Date()), 0, accuracy: 5)
    }

    func testLimitsDropTheOldestRequests() async throws {
        let now = Date()
        let writer = store(.init(maxAge: 100, maxRequestsPerApp: 2, maxBytes: 1_000_000))
        writer.record(record("expired", at: now.addingTimeInterval(-200)))
        for (offset, id) in ["old", "mid", "new"].enumerated() {
            writer.record(record(id, at: now.addingTimeInterval(Double(offset - 10))))
        }
        writer.record(record("other", app: "com.b", at: now.addingTimeInterval(-50)))
        let kept = try await writer.load(now: now).map(\.id)
        XCTAssertEqual(kept, ["other", "mid", "new"])
    }

    func testSizeLimitKeepsTheNewest() async throws {
        let now = Date()
        let body = String(repeating: "x", count: 10_000)
        let writer = store(.init(maxAge: 1_000, maxBytes: 30_000))
        for offset in 0..<5 { writer.record(record("\(offset)", at: now.addingTimeInterval(Double(offset - 10)), body: body)) }
        let kept = try await writer.load(now: now).map(\.id)
        XCTAssertEqual(kept, ["3", "4"])
    }

    func testDeletedRequestsLeaveNothingInTheFile() async throws {
        let writer = store()
        writer.record(record("gone", app: "com.a"))
        writer.record(record("stays", app: "com.b"))
        writer.flushNow()
        writer.record(record("unwritten", app: "com.a"))
        writer.delete(clientKey: "device|com.a")
        writer.flushNow()
        let kept = try await writer.load().map(\.id)
        XCTAssertEqual(kept, ["stays"])
        let bytes = try Data(contentsOf: file)
        XCTAssertNil(bytes.range(of: Data("marker-gone".utf8)))
        XCTAssertNotNil(bytes.range(of: Data("marker-stays".utf8)))
    }

    func testOnlyTheUserCanReadTheFile() async throws {
        let writer = store()
        writer.record(record("1"))
        writer.flushNow()
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testAnErasedStoreStartsOverUnlessItWasClosed() async throws {
        let writer = store()
        writer.record(record("1"))
        writer.flushNow()
        try await writer.erase(closing: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        writer.record(record("2"))
        let kept = try await writer.load().map(\.id)
        XCTAssertEqual(kept, ["2"])

        try await writer.erase(closing: true)
        writer.record(record("3"))
        writer.flushNow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAFileThatIsNotADatabaseIsReportedAndKept() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 4_096).write(to: file)
        do {
            _ = try await store().load()
            XCTFail("Loading should fail")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testADamagedFileIsKeptAsideWhileANewOneStarts() async throws {
        let first = store()
        for number in 0..<40 { first.record(record("\(number)", body: String(repeating: "x", count: 2_000))) }
        first.flushNow()
        let whole = try Data(contentsOf: file)
        let half = whole.prefix(whole.count / 2)
        try half.write(to: file)

        let reopened = store()
        do {
            _ = try await reopened.load()
            XCTFail("Loading should fail")
        } catch let error as SQLiteError {
            XCTAssertTrue(error.isDamage, error.message)
        }
        let aside = try await reopened.setAsideDamagedFile()
        XCTAssertEqual(try Data(contentsOf: aside), half)

        reopened.record(record("after"))
        let kept = try await reopened.load().map(\.id)
        XCTAssertEqual(kept, ["after"])

        try await reopened.erase(closing: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.path), "clearing deletes the tokens in it too")
    }
}
