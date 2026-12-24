import Network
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
}

private final class CacheableServer: Sendable {
    static let bodySize = 4_096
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
            guard data != nil, !done, error == nil else { return connection.cancel() }
            connection.send(content: response, completion: .contentProcessed { _ in answer(connection) })
        }
    }
}
