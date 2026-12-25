import Network
import os
import XCTest
@testable import Snag

final class SnagTaskRequestTests: XCTestCase {

    /// URLSession's cache adds a property to a request when its response varies by encoding. A concurrent copy of that request crashes.
    func testCapturingWhileTheCacheStoresResponsesDoesNotCrash() async throws {
        let settings = await SnagConfiguration().settings
        let controller = SnagController(settings: settings)
        let injector = SnagSessionInjector(delegate: controller)
        injector.install()
        let server = try await CacheableServer.start()
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)

        let end = Date().addingTimeInterval(4)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for worker in 0..<24 {
                group.addTask {
                    var count = 0
                    while Date() < end {
                        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/?w=\(worker)&n=\(count)"))
                        let request = NSMutableURLRequest(url: url)
                        URLProtocol.setProperty(true, forKey: "marked", in: request)
                        let (data, _) = try await session.data(for: request as URLRequest)
                        XCTAssertEqual(data.count, CacheableServer.bodySize)
                        count += 1
                    }
                }
            }
            try await group.waitForAll()
        }
        withExtendedLifetime((controller, injector)) {}
    }

    func testARedirectedPostIsShownAsTheRequestThatWasSent() async throws {
        let shown = try await shownAfterRedirect(from: "redirect")
        XCTAssertEqual(shown.method, "GET")
        XCTAssertEqual(shown.url?.path, "/final")
        XCTAssertEqual(shown.status, "200")
    }

    /// The first row of a request can be sent when its redirect has already been answered.
    func testAnAnswerIsShownWithTheRequestItBelongsTo() async throws {
        let server = try await CacheableServer.start()
        defer { server.stop() }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/redirect")))
        request.httpMethod = "POST"
        let answered = expectation(description: "The redirect is answered")
        let task = URLSession(configuration: .ephemeral).dataTask(with: request) { _, _, _ in answered.fulfill() }
        let carrier = SnagCarrier(task: task, maxBodyBytes: 1_024)
        task.resume()
        await fulfillment(of: [answered], timeout: 10)

        let shown = try XCTUnwrap(carrier.packet().requestInfo)
        XCTAssertEqual(shown.statusCode, "200")
        XCTAssertEqual(shown.requestMethod, "GET")
        XCTAssertEqual(shown.url?.path, "/final")
    }

    func testARedirectToAServerThatFailsShowsThatServer() async throws {
        let shown = try await shownAfterRedirect(from: "dead")
        XCTAssertEqual(shown.method, "GET")
        XCTAssertEqual(shown.url, URL(string: "http://127.0.0.1:9/gone"))
        XCTAssertEqual(shown.status, "ERR")
    }

    private func shownAfterRedirect(from path: String) async throws -> Shown {
        let recorder = Recorder()
        let configuration = await SnagConfiguration()
        await MainActor.run { configuration.carrierDelegate = recorder }
        let controller = SnagController(settings: await configuration.settings)
        let injector = SnagSessionInjector(delegate: controller)
        injector.install()
        let server = try await CacheableServer.start()
        defer { server.stop() }

        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/\(path)")))
        request.httpMethod = "POST"
        URLSession(configuration: .ephemeral).dataTask(with: request).resume()
        await fulfillment(of: [recorder.answered], timeout: 10)
        withExtendedLifetime((controller, injector)) {}
        return try XCTUnwrap(recorder.shown.withLock { $0 })
    }
}

private struct Shown {
    let method: String?
    let url: URL?
    let status: String?
}

/// Keeps the first packet that has a result.
private final class Recorder: SnagCarrierDelegate, Sendable {
    let shown = OSAllocatedUnfairLock<Shown?>(initialState: nil)
    let answered = XCTestExpectation(description: "The request has a result")

    func snagCarrierWillSendRequest(_ packet: SnagPacket) -> SnagPacket? {
        guard let info = packet.requestInfo, info.statusCode != "---" else { return packet }
        let isFirst = shown.withLock { shown in
            guard shown == nil else { return false }
            shown = Shown(method: info.requestMethod, url: info.url, status: info.statusCode)
            return true
        }
        if isFirst { answered.fulfill() }
        return packet
    }
}

private final class CacheableServer: Sendable {
    static let bodySize = 4_096
    private static let redirects = ["POST /redirect ": "/final", "POST /dead ": "http://127.0.0.1:9/gone"]
    private static let response = Data("""
        HTTP/1.1 200 OK\r
        Content-Length: \(bodySize)\r
        Cache-Control: public, max-age=600\r
        Vary: Accept-Encoding\r
        \r

        """.utf8) + Data(repeating: 120, count: bodySize)

    private let listener: NWListener
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() async throws -> CacheableServer {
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
        return CacheableServer(listener: listener, port: port)
    }

    func stop() { listener.cancel() }

    private static func answer(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, done, error in
            guard let data, !done, error == nil else { return connection.cancel() }
            let request = String(decoding: data, as: UTF8.self)
            let location = redirects.first { request.hasPrefix($0.key) }?.value
            let redirect = location.map { Data("HTTP/1.1 302 Found\r\nLocation: \($0)\r\nContent-Length: 0\r\n\r\n".utf8) }
            connection.send(content: redirect ?? response, completion: .contentProcessed { _ in answer(connection) })
        }
    }
}
