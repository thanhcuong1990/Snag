/// The source files of an exported test.
enum FlowTestCode {

    static func swiftTest(_ calls: [String]) -> String {
        """
        import Foundation
        import XCTest

        /// Runs a recorded flow with the answers in the "fixtures" folder beside this file, without a network.
        final class RecordedFlowTests: XCTestCase {

            func testRecordedFlow() async throws {
                let flow = RecordedFlow(Self.calls, fixtures: Self.fixtures)
                flow.start()
                defer { flow.stop() }

                // Replace this line with the code that runs the flow, then check what it produced.
                // Give flow.configuration to code that makes its own URLSession.
                try await flow.replay()

                XCTAssertEqual(flow.unsent, [], "Recorded requests that were not sent")
                XCTAssertEqual(flow.unexpected, [], "Requests that were not recorded")
            }

            private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fixtures")

            private static let calls: [RecordedFlow.Call] = [
                \(calls.joined(separator: "\n        "))
            ]
        }

        """
    }

    static let swift = #"""
        import Foundation

        /// Answers requests with recorded responses. A request fits a recorded one with the same method and path, on any host.
        final class RecordedFlow: @unchecked Sendable {

            struct Call: Sendable {
                let method: String
                let path: String
                /// Nil stands for any value.
                let query: [String: String?]
                let status: Int
                let headers: [String: String]
                let file: String?

                init(_ method: String, _ path: String, query: [String: String?] = [:], status: Int, headers: [String: String] = [:], file: String? = nil) {
                    self.method = method
                    self.path = path
                    self.query = query
                    self.status = status
                    self.headers = headers
                    self.file = file
                }

                var name: String { "\(method) \(path)" }
            }

            struct Failure: Error, CustomStringConvertible {
                let description: String
            }

            private let calls: [Call]
            private let fixtures: URL
            private let lock = NSLock()
            private var sent = Set<Int>()
            private var notRecorded: [String] = []

            init(_ calls: [Call], fixtures: URL) {
                self.calls = calls
                self.fixtures = fixtures
            }

            /// Answers URLSession.shared, and sessions made from `configuration`.
            func start() {
                RecordedFlowProtocol.active.flow = self
                URLProtocol.registerClass(RecordedFlowProtocol.self)
            }

            func stop() {
                URLProtocol.unregisterClass(RecordedFlowProtocol.self)
                RecordedFlowProtocol.active.flow = nil
            }

            var configuration: URLSessionConfiguration {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [RecordedFlowProtocol.self]
                return configuration
            }

            /// Recorded requests that were not sent, such as "GET /items".
            var unsent: [String] { lock.withLock { calls.indices.filter { !sent.contains($0) }.map { calls[$0].name } } }

            /// Requests that were sent and not recorded.
            var unexpected: [String] { lock.withLock { notRecorded } }

            /// Sends every recorded request once, and checks each answer.
            func replay() async throws {
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }
                for call in calls {
                    var components = URLComponents()
                    components.scheme = "https"
                    components.host = "recorded.test"
                    components.path = call.path
                    if !call.query.isEmpty { components.queryItems = call.query.map { URLQueryItem(name: $0.key, value: $0.value ?? "any") } }
                    guard let url = components.url else { throw Failure(description: "\(call.name) has no valid address") }
                    var request = URLRequest(url: url)
                    request.httpMethod = call.method
                    let (data, response) = try await session.data(for: request, delegate: RecordedFlowRedirects())
                    guard (response as? HTTPURLResponse)?.statusCode == call.status, try data == body(of: call) else {
                        throw Failure(description: "\(call.name) was not answered as recorded")
                    }
                }
            }

            fileprivate func answer(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
                guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
                let method = request.httpMethod ?? "GET", path = components.path.isEmpty ? "/" : components.path
                let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { "\($0),\($1)" }
                let found: Call? = lock.withLock {
                    let fitting = calls.indices.filter { calls[$0].method == method && calls[$0].path == path }
                    guard let best = fitting.map({ Self.likeness(calls[$0].query, query) }).max() else {
                        notRecorded.append("\(method) \(path)")
                        return nil
                    }
                    // Repeated requests get their answers in the recorded order, and then the last one again.
                    let closest = fitting.filter { Self.likeness(calls[$0].query, query) == best }
                    guard let index = closest.first(where: { !sent.contains($0) }) ?? closest.last else { return nil }
                    sent.insert(index)
                    return calls[index]
                }
                guard let found else { throw URLError(.resourceUnavailable) }
                guard let response = HTTPURLResponse(url: url, statusCode: found.status, httpVersion: "HTTP/1.1", headerFields: found.headers) else {
                    throw URLError(.badServerResponse)
                }
                return (response, try body(of: found))
            }

            private func body(of call: Call) throws -> Data {
                try call.file.map { try Data(contentsOf: fixtures.appendingPathComponent($0)) } ?? Data()
            }

            private static func likeness(_ recorded: [String: String?], _ query: [String: String]) -> Int {
                let same = recorded.filter { name, value in query[name].map { value == nil || value == $0 } ?? false }.count
                return 2 * same - recorded.count - query.count
            }
        }

        private final class RecordedFlowProtocol: URLProtocol {

            final class Active: @unchecked Sendable {
                private let lock = NSLock()
                private var current: RecordedFlow?

                var flow: RecordedFlow? {
                    get { lock.withLock { current } }
                    set { lock.withLock { current = newValue } }
                }
            }

            static let active = Active()

            override class func canInit(with request: URLRequest) -> Bool {
                active.flow != nil && ["http", "https"].contains(request.url?.scheme?.lowercased() ?? "")
            }

            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                do {
                    guard let flow = Self.active.flow else { throw URLError(.cancelled) }
                    let (response, data) = try flow.answer(request)
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }

            override func stopLoading() {}
        }

        /// Keeps a recorded redirect as the answer.
        private final class RecordedFlowRedirects: NSObject, URLSessionTaskDelegate {

            func urlSession(
                _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) {
                completionHandler(nil)
            }
        }

        """#

    static func kotlinTest(_ calls: [String], resources: String) -> String {
        """
        import okhttp3.OkHttpClient
        import org.junit.Assert.assertEquals
        import org.junit.Test

        /** Runs a recorded flow with the answers in the test resources folder "\(resources)", without a network. */
        class RecordedFlowTest {

            @Test
            fun recordedFlow() {
                val flow = RecordedFlow(calls, resources = "/\(resources)")
                val client = OkHttpClient.Builder().addInterceptor(flow).build()

                // Replace this line with the code that runs the flow with client, then check what it produced.
                flow.replay(client)

                assertEquals("Recorded requests that were not sent", emptyList<String>(), flow.unsent)
                assertEquals("Requests that were not recorded", emptyList<String>(), flow.unexpected)
            }

            private val calls = listOf(
                \(calls.joined(separator: "\n        "))
            )
        }

        """
    }

    static let kotlin = #"""
        import okhttp3.HttpUrl
        import okhttp3.Interceptor
        import okhttp3.MediaType.Companion.toMediaTypeOrNull
        import okhttp3.OkHttpClient
        import okhttp3.Protocol
        import okhttp3.Request
        import okhttp3.RequestBody.Companion.toRequestBody
        import okhttp3.Response
        import okhttp3.ResponseBody.Companion.toResponseBody
        import java.io.IOException

        /**
         * Answers requests with recorded responses. A request fits a recorded one with the same method and path, on any host.
         * Add it as the last interceptor of a client.
         */
        class RecordedFlow(private val calls: List<Call>, private val resources: String) : Interceptor {

            /** A null in [query] stands for any value. */
            data class Call(
                val method: String,
                val path: String,
                val query: Map<String, String?> = emptyMap(),
                val status: Int,
                val headers: Map<String, String?> = emptyMap(),
                val file: String? = null,
            ) {
                val name get() = "$method $path"
            }

            private val sent = mutableSetOf<Int>()
            private val notRecorded = mutableListOf<String>()

            /** Recorded requests that were not sent, such as "GET /items". */
            val unsent: List<String> get() = synchronized(this) { calls.indices.filter { it !in sent }.map { calls[it].name } }

            /** Requests that were sent and not recorded. */
            val unexpected: List<String> get() = synchronized(this) { notRecorded.toList() }

            override fun intercept(chain: Interceptor.Chain): Response {
                val request = chain.request()
                val call = find(request) ?: throw IOException("${request.method} ${path(request.url)} was not recorded")
                val builder = Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(call.status).message("Recorded")
                call.headers.forEach { (name, value) -> if (value != null) builder.header(name, value) }
                val type = call.headers.entries.firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }?.value
                return builder.body(body(call).toResponseBody(type?.toMediaTypeOrNull())).build()
            }

            /** Sends every recorded request once, and checks each answer. */
            fun replay(client: OkHttpClient) {
                val direct = client.newBuilder().followRedirects(false).build()
                for (call in calls) {
                    val url = HttpUrl.Builder().scheme("https").host("recorded.test")
                    call.path.removePrefix("/").split("/").forEach { url.addPathSegment(it) }
                    call.query.forEach { (name, value) -> url.addQueryParameter(name, value ?: "any") }
                    val body = if (call.method in setOf("POST", "PUT", "PATCH")) ByteArray(0).toRequestBody() else null
                    direct.newCall(Request.Builder().url(url.build()).method(call.method, body).build()).execute().use { response ->
                        check(response.code == call.status && response.peekBody(Long.MAX_VALUE).bytes().contentEquals(body(call))) {
                            "${call.name} was not answered as recorded"
                        }
                    }
                }
            }

            private fun find(request: Request): Call? {
                synchronized(this) {
                    val fitting = calls.indices.filter { calls[it].method == request.method && calls[it].path == path(request.url) }
                    if (fitting.isEmpty()) {
                        notRecorded += "${request.method} ${path(request.url)}"
                        return null
                    }
                    val query = request.url.queryParameterNames.associateWith { name -> request.url.queryParameterValues(name).joinToString(",") { it.orEmpty() } }
                    val best = fitting.maxOf { likeness(calls[it].query, query) }
                    // Repeated requests get their answers in the recorded order, and then the last one again.
                    val closest = fitting.filter { likeness(calls[it].query, query) == best }
                    val index = closest.firstOrNull { it !in sent } ?: closest.last()
                    sent += index
                    return calls[index]
                }
            }

            private fun likeness(recorded: Map<String, String?>, query: Map<String, String>): Int {
                val same = recorded.count { (name, value) -> name in query && (value == null || value == query[name]) }
                return 2 * same - recorded.size - query.size
            }

            private fun path(url: HttpUrl) = "/" + url.pathSegments.joinToString("/")

            private fun body(call: Call): ByteArray {
                val file = call.file ?: return ByteArray(0)
                val stream = javaClass.getResourceAsStream("$resources/$file") ?: throw IOException("The test resources have no $resources/$file")
                return stream.use { it.readBytes() }
            }
        }

        """#
}
