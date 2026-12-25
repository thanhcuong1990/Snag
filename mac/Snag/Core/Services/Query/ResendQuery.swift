import Foundation

/// A query that sends a captured request again, with the parts it names replaced.
struct ResendQuery: Equatable, Sendable {

    var id: String
    var method: String?
    var url: String?
    /// An empty value removes the header.
    var headers: [String: String] = [:]
    /// Empty text removes the body.
    var body: String?
    var maxBodyBytes: Int?
    var reveal = false

    static let commandName = "resend"

    /// Nil when the query's command is not `resend`.
    static func parse(_ data: Data) throws(QueryError) -> ResendQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              (fields["command"] as? String)?.lowercased() == commandName else { return nil }
        let reader = FieldReader(fields: fields)
        try reader.allow(["id", "method", "url", "headers", "body", "maxBodyBytes", "reveal"])
        guard let id = try reader.string("id") else { throw .badRequest("“resend” needs the request’s “id”.") }
        var query = ResendQuery(id: id)
        query.method = try reader.string("method")?.uppercased()
        query.url = try reader.string("url")
        query.maxBodyBytes = try reader.integer("maxBodyBytes", in: 0...QueryRequest.maxBodyBytesCeiling)
        query.reveal = try reader.bool("reveal") ?? false
        if let value = fields["headers"] {
            guard let headers = value as? [String: String] else { throw .badRequest("“headers” must be an object of strings.") }
            query.headers = headers
        }
        if let value = fields["body"] {
            guard let text = value as? String else { throw .badRequest("“body” must be a string. Send JSON as text.") }
            query.body = text
        }
        return query
    }

    /// The request to send. It goes only to the server `original` went to, because it carries that server's credentials.
    func request(for original: SnagPacket) throws(QueryError) -> URLRequest {
        try refuseHiddenValues()
        guard let info = original.requestInfo, let capturedURL = info.url else {
            throw .badRequest("Request “\(id)” has no URL to send to.")
        }
        var data = RequestDraftData.from(original)
        if let method {
            data.method = method
        } else if info.requestMethod == nil {
            throw .badRequest("Snag does not know the method of request “\(id)”. Pass “method”.")
        }
        if let url {
            guard let origin = Self.origin(of: url), origin == Self.origin(of: capturedURL) else {
                throw .badRequest("“url” must be a full URL on the server the request went to, because the request carries its credentials.")
            }
            data.url = url
            data.queryParams = RequestDraftData.parseQueryItems(from: url)
        }
        for (name, value) in headers {
            data.headers.removeAll { $0.key.caseInsensitiveCompare(name) == .orderedSame }
            if !value.isEmpty { data.headers.append(DraftKeyValue(key: name, value: value)) }
        }
        if let body {
            data.bodyBase64 = body.isEmpty ? nil : Data(body.utf8).base64EncodedString()
            if data.effectiveContentType == nil, RequestDraftData.isJSONBody(data.bodyBase64) {
                data.bodyContentType = "application/json"
            }
        }
        do {
            return try data.toURLRequest()
        } catch {
            throw .badRequest(error.localizedDescription)
        }
    }

    /// Replies mask secrets, so a value copied from one would reach the server as dots.
    private func refuseHiddenValues() throws(QueryError) {
        let texts = [url, body].compactMap { $0 } + headers.values
        guard texts.contains(where: { $0.contains(SecretMasking.dots) || $0.contains(SecretMasking.encodedDots) }) else { return }
        throw .badRequest("A value holds the dots of a hidden secret. Leave that part out to send it as captured.")
    }

    private static func origin(of url: String) -> String? {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        return "\(scheme)://\(host):\(parts.port ?? (scheme == "https" ? 443 : 80))"
    }
}

/// Sends a captured request from this Mac and lists it with the app's own requests.
@MainActor
enum RequestResender {

    /// The longest a request may take, from start to last byte.
    nonisolated static let timeout: TimeInterval = 60
    nonisolated private static let bodyLimit = 5 * 1024 * 1024

    /// Returns the new request's id at once. `finished` runs when its response is listed.
    static func start(_ query: ResendQuery, finished: @escaping @Sendable () -> Void) throws(QueryError) -> String {
        guard SettingsManager.shared.allowsResendQueries else {
            throw .notAllowed("Resending is off, because it sends a real request that can change data. The person using Snag can turn it on in Snag › Settings: “Let AI tools and scripts resend requests”.")
        }
        guard let original = SnagController.shared.packet(id: query.id) else {
            throw .notFound("No captured request has id “\(query.id)”.")
        }
        guard let project = original.project, let device = original.device else {
            throw .badRequest("Request “\(query.id)” does not say which app sent it.")
        }
        let request = try query.request(for: original)
        let id = UUID().uuidString
        let started = Date()

        func list(_ info: SnagRequestInfo) {
            SnagController.shared.receive(
                SnagPacket(id: id, requestInfo: info, project: project, device: device, receivedAt: started))
        }
        list(info(of: request, from: original.id, started: started))
        Task {
            list(await send(request, from: original.id, started: started))
            finished()
        }
        return id
    }

    private static func send(_ request: URLRequest, from original: String, started: Date) async -> SnagRequestInfo {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request, delegate: RedirectRefuser())
            return info(of: request, from: original, started: started, response: response as? HTTPURLResponse, data: data)
        } catch {
            return info(of: request, from: original, started: started, error: error.localizedDescription)
        }
    }

    private static func info(
        of request: URLRequest, from original: String, started: Date,
        response: HTTPURLResponse? = nil, data: Data? = nil, error: String? = nil
    ) -> SnagRequestInfo {
        let isFinished = response != nil || error != nil
        let headers = response.map { response in
            Dictionary(uniqueKeysWithValues: response.allHeaderFields.map { (String(describing: $0), String(describing: $1)) })
        }
        return SnagRequestInfo(
            url: request.url?.absoluteString,
            requestHeaders: request.allHTTPHeaderFields,
            requestBody: request.httpBody?.base64EncodedString(),
            requestMethod: request.httpMethod.map(RequestMethod.init(rawValue:)),
            responseHeaders: headers,
            responseData: data.map { $0.prefix(bodyLimit).base64EncodedString() },
            statusCode: response.map { String($0.statusCode) } ?? (error == nil ? nil : "ERR"),
            startDate: started,
            endDate: isFinished ? Date() : nil,
            responseBodyTruncated: (data?.count ?? 0) > bodyLimit,
            resentFrom: original,
            error: error)
    }
}

/// Returns a redirect as the response: following it could hand the credentials to another server.
private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
