import Network
import os
import XCTest
@testable import Snag

final class SnagTaskTimingTests: XCTestCase {

    private var server: PacedServer!
    private let recorder = TimingRecorder()
    private var controller: SnagController!
    private var injector: SnagSessionInjector!
    /// `URLSession.shared` reuses connections of other tests.
    private let session = URLSession(configuration: .ephemeral)

    override func setUp() async throws {
        server = try await PacedServer.start()
        let configuration = await SnagConfiguration()
        let recorder = recorder
        await MainActor.run { configuration.carrierDelegate = recorder }
        controller = SnagController(settings: await configuration.settings)
        injector = SnagSessionInjector(delegate: controller)
        injector.install()
    }

    override func tearDown() {
        session.invalidateAndCancel()
        server.stop()
    }

    private func load(_ path: String, timeout: TimeInterval = 10) async throws -> SnagRequestInfo {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://user:pass@127.0.0.1:\(server.port)\(path)")))
        request.timeoutInterval = timeout
        let ended = expectation(description: "Snag shows the end of \(path)")
        recorder.next.withLock { $0 = (nil, ended) }
        session.dataTask(with: request).resume()
        await fulfillment(of: [ended], timeout: 15)
        return try XCTUnwrap(recorder.next.withLock { $0.info })
    }

    private func length(_ name: String, _ timing: SnagRequestTiming) -> TimeInterval? {
        timing.phases.first { $0.name == name }.map { $0.end.timeIntervalSince($0.start) }
    }

    func testSeparatesTheServersWorkFromTheDownload() async throws {
        let info = try await load("/slow")
        let timing = try XCTUnwrap(info.timing?.first)
        XCTAssertEqual(info.timing?.count, 1)
        XCTAssertNil(timing.url)
        XCTAssertNotNil(length("connect", timing))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(length("waiting", timing)), PacedServer.pause * 0.9)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(length("download", timing)), PacedServer.pause * 0.9)
        for (phase, next) in zip(timing.phases, timing.phases.dropFirst()) {
            XCTAssertLessThanOrEqual(phase.end, next.start, "\(phase.name) overlaps \(next.name)")
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(timing.phases.last).end, try XCTUnwrap(info.endDate))

        let repeated = try await load("/slow")
        let second = try XCTUnwrap(repeated.timing?.first)
        XCTAssertEqual(second.reusedConnection, true)
        XCTAssertNil(length("connect", second))
    }

    func testARedirectIsTimedOnItsOwnAndHidesSecrets() async throws {
        let info = try await load("/redirect?token=secret")
        let timing = try XCTUnwrap(info.timing)
        XCTAssertEqual(timing.map(\.url), ["/redirect", "/slow"].map { "http://127.0.0.1:\(server.port)\($0)" })
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(length("waiting", timing[1])), PacedServer.pause * 0.9)
    }

    func testAResponseFromTheCacheSaysSo() async throws {
        _ = try await load("/cached")
        let repeated = try await load("/cached")
        let timing = try XCTUnwrap(repeated.timing)
        XCTAssertEqual(timing, [SnagRequestTiming(fromCache: true, phases: [])])
    }

    func testAFailedRequestShowsWhereItStopped() async throws {
        let info = try await load("/silent", timeout: 0.5)
        XCTAssertEqual(info.statusCode, "ERR")
        let last = try XCTUnwrap(info.timing?.last?.phases.last)
        XCTAssertEqual(last.name, "waiting")
        XCTAssertEqual(last.end, info.endDate)

        let cut = try await load("/cut")
        XCTAssertEqual(cut.timing?.last?.phases.last?.name, "download")
    }
}

private final class TimingRecorder: SnagCarrierDelegate, Sendable {
    let next = OSAllocatedUnfairLock<(info: SnagRequestInfo?, ended: XCTestExpectation?)>(initialState: (nil, nil))

    func snagCarrierWillSendRequest(_ packet: SnagPacket) -> SnagPacket? {
        guard let info = packet.requestInfo, info.endDate != nil else { return packet }
        next.withLock { state in
            state.info = info
            state.ended?.fulfill()
            state.ended = nil
        }
        return packet
    }
}

/// Waits before it answers and again before the last part of the body.
private final class PacedServer: Sendable {
    static let pause: TimeInterval = 0.1

    private let listener: NWListener
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() async throws -> PacedServer {
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            answer(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    if let port = listener?.port {
                        continuation.resume(returning: port.rawValue)
                    } else {
                        continuation.resume(throwing: URLError(.cannotFindHost))
                    }
                case .failed(let error):
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: .global())
        }
        return PacedServer(listener: listener, port: port)
    }

    func stop() { listener.cancel() }

    private static func answer(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, done, error in
            guard let data, !done, error == nil else { return connection.cancel() }
            let path = String(decoding: data, as: UTF8.self).split(separator: " ").dropFirst().first?.prefix { $0 != "?" } ?? ""
            let size = 40_000
            switch path {
            case "/silent": break
            case "/redirect":
                send("HTTP/1.1 302 Found\r\nLocation: /slow\r\nContent-Length: 0\r\n\r\n", on: connection) { answer(connection) }
            case "/cached":
                send("HTTP/1.1 200 OK\r\nCache-Control: max-age=600\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}", on: connection) {
                    answer(connection)
                }
            default:
                let half = String(repeating: "a", count: size / 2)
                DispatchQueue.global().asyncAfter(deadline: .now() + pause) {
                    send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: \(size)\r\n\r\n" + half, on: connection) {
                        DispatchQueue.global().asyncAfter(deadline: .now() + pause) {
                            guard path != "/cut" else { return connection.cancel() }
                            send(half, on: connection) { answer(connection) }
                        }
                    }
                }
            }
        }
    }

    private static func send(_ text: String, on connection: NWConnection, then next: @escaping @Sendable () -> Void) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
            if error == nil { next() }
        })
    }
}
