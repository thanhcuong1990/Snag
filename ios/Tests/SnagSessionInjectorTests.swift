import Network
import os
import XCTest
@testable import Snag

final class SnagSessionInjectorTests: XCTestCase {

    /// URLSession guesses the type of these responses and reports their first bytes twice.
    func testABodyWhoseTypeIsGuessedIsReportedOnce() async throws {
        for type in ["", "text/plain", "image/jpeg", "application/json"] {
            for size in [1, 10, 511, 512, 4_096, 200_000] {
                for isSlow in [false, true] {
                    try await checkReport(of: Answer(type: type, size: size, isSlow: isSlow))
                }
            }
        }
    }

    func testABodyIsReportedOnceWhenTheAppAcceptsTheResponseLate() async throws {
        for size in [10, 4_096] {
            let app = SlowApp()
            let answer = Answer(type: "text/plain", size: size, isSlow: true)
            try await checkReport(of: answer) { url in
                let session = URLSession(configuration: .ephemeral, delegate: app, delegateQueue: nil)
                let task = session.dataTask(with: url)
                task.resume()
                task.suspend()
                task.resume()
                await self.fulfillment(of: [app.finished], timeout: 10)
                session.finishTasksAndInvalidate()
                return app.body.withLock { $0 }
            }
        }
    }

    /// The system sends these from another process and reports only their end to the app.
    func testABackgroundTaskIsReportedAsFinished() async throws {
        let report = Report()
        let injector = SnagSessionInjector(delegate: report)
        injector.install()
        let server = try await TypedServer.start(Answer(type: "text/plain", size: 10, isSlow: false))
        defer { server.stop() }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("upload".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/")))
        request.httpMethod = "POST"

        for kind in ["download", "upload"] {
            report.events.withLock { $0.removeAll() }
            let app = BackgroundApp()
            let session = URLSession(configuration: .background(withIdentifier: UUID().uuidString), delegate: app, delegateQueue: nil)
            let task = kind == "upload" ? session.uploadTask(with: request, fromFile: file) : session.downloadTask(with: request)
            task.resume()
            await fulfillment(of: [app.finished], timeout: 20)
            XCTAssertEqual((task.response as? HTTPURLResponse)?.statusCode, 200, kind)
            XCTAssertEqual(report.events.withLock { $0 }, [.finish], kind)
            session.invalidateAndCancel()
        }
        withExtendedLifetime(injector) {}
    }

    private func checkReport(of answer: Answer, load: ((URL) async throws -> Data)? = nil) async throws {
        let report = Report()
        let injector = SnagSessionInjector(delegate: report)
        injector.install()
        let server = try await TypedServer.start(answer)
        defer { server.stop() }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/"))
        let load = load ?? { try await URLSession(configuration: .ephemeral).data(from: $0).0 }

        let received = try await load(url)

        XCTAssertEqual(received, answer.body, "\(answer)")
        report.events.withLock { events in
            XCTAssertEqual(events.first, .response(200), "\(answer)")
            XCTAssertEqual(events.last, .finish, "\(answer)")
            XCTAssertEqual(events.filter { $0 == .response(200) }.count, 1, "\(answer)")
            let reported = events.reduce(into: Data()) { if case .data(let piece) = $1 { $0.append(piece) } }
            XCTAssertEqual(reported, answer.body, "\(answer) was reported as \(reported.count) bytes")
        }
        withExtendedLifetime(injector) {}
    }
}

private struct Answer {
    let type: String
    let size: Int
    let isSlow: Bool

    /// No two pieces are alike, so a missing, repeated or misplaced one shows.
    var body: Data { Data((0..<size).map { UInt8(97 + $0 / 7 % 26) }) }
    var head: Data {
        Data("HTTP/1.1 200 OK\r\n\(type.isEmpty ? "" : "Content-Type: \(type)\r\n")Content-Length: \(size)\r\nConnection: close\r\n\r\n".utf8)
    }
}

private final class Report: SnagSessionInjectorDelegate, Sendable {
    enum Event: Equatable {
        case response(Int)
        case data(Data)
        case finish
    }

    let events = OSAllocatedUnfairLock<[Event]>(initialState: [])

    func sessionInjector(_ injector: SnagSessionInjector, didStart dataTask: URLSessionTask) {}
    func sessionInjector(_ injector: SnagSessionInjector, startOf task: URLSessionTask) -> SnagSimulator.Start { .now }

    func sessionInjector(_ injector: SnagSessionInjector, didReceiveResponse dataTask: URLSessionTask, response: URLResponse) {
        guard let response = response as? HTTPURLResponse else { return XCTFail("\(response) is not an HTTP response") }
        events.withLock { $0.append(.response(response.statusCode)) }
    }

    func sessionInjector(_ injector: SnagSessionInjector, didReceiveData dataTask: URLSessionTask, data: Data) {
        events.withLock { $0.append(.data(data)) }
    }

    func sessionInjector(_ injector: SnagSessionInjector, didFinish dataTask: URLSessionTask, error: String?) {
        events.withLock { $0.append(.finish) }
    }
}

private final class SlowApp: NSObject, URLSessionDataDelegate, Sendable {
    let finished = XCTestExpectation(description: "The request has finished")
    let body = OSAllocatedUnfairLock(initialState: Data())

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { completionHandler(.allow) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        body.withLock { $0.append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        XCTAssertNil(error)
        finished.fulfill()
    }
}

private final class BackgroundApp: NSObject, URLSessionDownloadDelegate, Sendable {
    let finished = XCTestExpectation(description: "The request has finished")

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        XCTAssertNil(error)
        finished.fulfill()
    }
}

private final class TypedServer: Sendable {
    private let listener: NWListener
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start(_ answer: Answer) async throws -> TypedServer {
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                send(answer, on: connection)
            }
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
        return TypedServer(listener: listener, port: port)
    }

    func stop() { listener.cancel() }

    private static func send(_ answer: Answer, on connection: NWConnection) {
        guard answer.isSlow else {
            return connection.send(content: answer.head + answer.body, isComplete: true, completion: .contentProcessed { _ in })
        }
        connection.send(content: answer.head, completion: .contentProcessed { _ in
            sendPieces(of: answer.body, on: connection)
        })
    }

    /// Each piece waits for the one before it, so they stay in order on a busy machine.
    private static func sendPieces(of body: Data, on connection: NWConnection) {
        let size = max(1, body.count / 3)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
            send(body.prefix(size), then: body.dropFirst(size))
        }

        @Sendable func send(_ piece: Data, then rest: Data) {
            connection.send(content: piece, isComplete: rest.isEmpty, completion: .contentProcessed { error in
                guard error == nil, !rest.isEmpty else { return }
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { send(rest.prefix(size), then: rest.dropFirst(size)) }
            })
        }
    }
}
