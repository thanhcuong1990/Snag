import Foundation

extension RequestDraftData {

    /// Captured headers arrive as `[String: String]`, so duplicate keys are already
    /// collapsed at capture time and cannot be recovered here.
    static func from(_ packet: SnagPacket) -> RequestDraftData {
        let info = packet.requestInfo
        let url = info?.url ?? ""
        let method = info?.requestMethod?.rawValue ?? "GET"

        let capturedHeaders: [DraftKeyValue] = (info?.requestHeaders ?? [:])
            .sorted(by: { $0.key < $1.key })
            .map { DraftKeyValue(key: $0.key, value: $0.value) }

        // Transport headers describe the captured connection, not the edited request: a stale
        // Content-Length after a body edit makes servers reject or hang on the request.
        let headerRows = capturedHeaders.map { row -> DraftKeyValue in
            var row = row
            if isTransportManaged(row.key) { row.enabled = false }
            return row
        }

        let queryRows: [DraftKeyValue] = parseQueryItems(from: url)

        // Capture body as the same base64 the packet stores; binary-safe.
        let body = info?.requestBody
        // Android captures in an OkHttp interceptor, before OkHttp adds Content-Type from the
        // RequestBody, so JSON bodies often arrive without one. Resent without it, URLSession
        // labels the body application/x-www-form-urlencoded and JSON APIs reject it.
        let contentType = info?.requestContentType ?? (Self.isJSONBody(body) ? "application/json" : nil)
        let encoding: BodyEncoding = {
            guard let ct = contentType?.lowercased() else { return .text }
            if ct.contains("json") { return .json }
            if ct.contains("text") || ct.contains("xml") || ct.contains("urlencoded") || ct.contains("javascript") {
                return .text
            }
            return .base64
        }()

        let duration: Double? = {
            guard let start = info?.startDate, let end = info?.endDate else { return nil }
            return end.timeIntervalSince(start) * 1000.0
        }()

        let origin = DraftOrigin(
            method: method,
            url: url,
            headers: capturedHeaders,
            bodyBase64: body,
            statusCode: info?.statusCode.flatMap { Int($0) },
            durationMS: duration,
            capturedAt: info?.startDate
        )

        return RequestDraftData(
            url: url,
            method: method,
            headers: headerRows,
            queryParams: queryRows,
            bodyBase64: body,
            bodyEncoding: encoding,
            bodyContentType: contentType,
            origin: origin
        )
    }

    private static func isJSONBody(_ base64: String?) -> Bool {
        guard let base64 = base64, let data = Data(base64Encoded: base64), !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) else { return false }
        return object is [String: Any] || object is [Any]
    }

    /// Headers URLSession derives from the request itself. Apple documents these as
    /// reserved: values set on a `URLRequest` are ignored or produce malformed requests.
    static let transportManagedHeaders: Set<String> = [
        "content-length", "host", "connection", "transfer-encoding",
        "keep-alive", "proxy-connection", "upgrade", "te"
    ]

    static func isTransportManaged(_ key: String) -> Bool {
        transportManagedHeaders.contains(key.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Methods URLSession refuses to send with a body.
    static let bodylessMethods: Set<String> = ["GET", "HEAD"]

    var hasBody: Bool {
        if bodyEncoding == .multipart {
            return multipartParts.contains { $0.enabled && !$0.name.isEmpty }
        }
        return !(bodyBase64 ?? "").isEmpty
    }

    /// The Content-Type that will be sent: an enabled header row wins over `bodyContentType`.
    var effectiveContentType: String? {
        if let row = headers.last(where: { $0.enabled && $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
            return row.value
        }
        return bodyContentType
    }

    /// Writes the Content-Type as a header row so the Headers tab and the request agree.
    mutating func setContentType(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        bodyContentType = nil
        if let idx = headers.lastIndex(where: { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
            if trimmed.isEmpty {
                headers.remove(at: idx)
            } else {
                headers[idx].value = trimmed
                headers[idx].enabled = true
            }
        } else if !trimmed.isEmpty {
            headers.append(DraftKeyValue(key: "Content-Type", value: trimmed))
        }
    }

    // MARK: - Changes against the captured request

    enum RowChange { case unchanged, modified, added }

    /// How a header row differs from the captured request. Nil when the draft has no origin.
    func headerChange(for row: DraftKeyValue) -> RowChange? {
        guard let origin = origin, !row.key.isEmpty else { return nil }
        guard let captured = origin.headers.first(where: { $0.key.caseInsensitiveCompare(row.key) == .orderedSame }) else {
            return .added
        }
        if captured.value != row.value { return .modified }
        // A transport header is disabled on import, so only an explicit change counts.
        let defaultEnabled = !Self.isTransportManaged(row.key)
        return row.enabled == defaultEnabled ? .unchanged : .modified
    }

    /// Captured headers the user deleted from the draft.
    var removedOriginHeaders: [DraftKeyValue] {
        guard let origin = origin else { return [] }
        return origin.headers.filter { captured in
            !headers.contains { $0.key.caseInsensitiveCompare(captured.key) == .orderedSame }
        }
    }

    var isModifiedFromOrigin: Bool {
        guard let origin = origin else { return false }
        if method.uppercased() != origin.method.uppercased() { return true }
        if rebuildURL() != Self.normalizedURL(origin.url) { return true }
        if (bodyBase64 ?? "") != (origin.bodyBase64 ?? "") { return true }
        if !removedOriginHeaders.isEmpty { return true }
        return headers.contains { row in
            guard let change = headerChange(for: row) else { return false }
            return change != .unchanged
        }
    }

    /// Restores method, URL, headers and body from the captured request; keeps id, name,
    /// options and the origin itself.
    mutating func revertToOrigin() {
        guard let origin = origin else { return }
        method = origin.method
        url = origin.url
        queryParams = Self.parseQueryItems(from: origin.url)
        headers = origin.headers.map { row in
            var row = row
            row.id = UUID().uuidString
            if Self.isTransportManaged(row.key) { row.enabled = false }
            return row
        }
        bodyBase64 = origin.bodyBase64
        multipartParts = []
        if bodyEncoding == .multipart { bodyEncoding = .text }
    }

    /// Decodes query items the way form-decoding servers read them: a raw `+` is a space,
    /// `%2B` is a plus. `rebuildURL` encodes them back unambiguously.
    static func parseQueryItems(from urlString: String) -> [DraftKeyValue] {
        guard let comps = URLComponents(string: urlString) else { return [] }
        return (comps.percentEncodedQueryItems ?? []).map {
            DraftKeyValue(key: decodeQueryComponent($0.name),
                          value: decodeQueryComponent($0.value ?? ""))
        }
    }

    private static func decodeQueryComponent(_ raw: String) -> String {
        let spaced = raw.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
    }

    /// The URL as `rebuildURL` would emit it, for comparing two URLs by meaning.
    static func normalizedURL(_ urlString: String) -> String {
        RequestDraftData(url: urlString, queryParams: parseQueryItems(from: urlString)).rebuildURL()
    }

    /// URL with the query stripped (scheme + host + path only). Used when query is edited
    /// and the URL has to be rebuilt from `queryParams`.
    var urlWithoutQuery: String {
        guard var comps = URLComponents(string: url) else { return url }
        comps.queryItems = nil
        comps.fragment = nil
        return comps.string ?? url
    }

    /// Rebuild the full URL from the base + enabled queryParams. Preserves order.
    /// Values are encoded strictly: `URLQueryItem` leaves `+`, `&` and `=` as-is, so a
    /// captured `%2B` would come back as `+` and reach the server as a space.
    func rebuildURL() -> String {
        guard var comps = URLComponents(string: url) else { return url }
        let enabled = queryParams.filter { $0.enabled && !$0.key.isEmpty }
        comps.percentEncodedQueryItems = enabled.isEmpty ? nil : enabled.map {
            URLQueryItem(name: Self.encodeQueryComponent($0.key),
                         value: Self.encodeQueryComponent($0.value))
        }
        return comps.string ?? url
    }

    private static let queryComponentAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#?")
        return set
    }()

    static func encodeQueryComponent(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: queryComponentAllowed) ?? s
    }

    /// Build a `URLRequest` ready for `RequestSender.send`. Throws `DraftValidationError`
    /// for any user-recoverable issue.
    func toURLRequest() throws -> URLRequest {
        let resolvedURLString = rebuildURL()
        guard let url = URL(string: resolvedURLString) else {
            throw DraftValidationError.invalidURL
        }
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw DraftValidationError.invalidScheme(url.scheme ?? "")
        }

        let upperMethod = method.trimmingCharacters(in: .whitespaces).uppercased()
        if Self.bodylessMethods.contains(upperMethod), hasBody {
            throw DraftValidationError.bodyNotAllowed(method: upperMethod)
        }

        var req = URLRequest(url: url)
        req.httpMethod = upperMethod
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = max(1, timeoutSeconds)

        let isMultipart = (bodyEncoding == .multipart)

        for h in headers where h.enabled && !h.key.isEmpty && !Self.isTransportManaged(h.key) {
            // RFC 7230 forbids CR/LF in field values.
            if h.key.rangeOfCharacter(from: .newlines) != nil ||
               h.value.rangeOfCharacter(from: .newlines) != nil {
                throw DraftValidationError.invalidHeader(h.key)
            }
            // Multipart auto-sets its own Content-Type with boundary; skip any user-set one.
            if isMultipart, h.key.caseInsensitiveCompare("Content-Type") == .orderedSame {
                continue
            }
            req.setValue(h.value, forHTTPHeaderField: h.key)
        }

        if !isMultipart, req.value(forHTTPHeaderField: "Content-Type") == nil,
           let ct = bodyContentType, !ct.isEmpty, hasBody {
            req.setValue(ct, forHTTPHeaderField: "Content-Type")
        }

        if isMultipart {
            let (data, contentType) = try Self.buildMultipartBody(parts: multipartParts)
            guard data.count <= DraftLimits.multipartMaxBytes else {
                throw DraftValidationError.bodyTooLarge
            }
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = data
        } else if let bodyBase64 = bodyBase64,
                  !bodyBase64.isEmpty,
                  let data = Data(base64Encoded: bodyBase64) {
            guard data.count <= DraftLimits.bodyMaxBytes else {
                throw DraftValidationError.bodyTooLarge
            }
            req.httpBody = data
        }

        return req
    }

    /// Encode the enabled parts as RFC 7578 `multipart/form-data`.
    /// Returns `(body, contentType)` where the content-type already includes the boundary.
    static func buildMultipartBody(parts: [DraftMultipartPart],
                                   boundary: String = "Boundary-\(UUID().uuidString)") throws -> (Data, String) {
        var body = Data()
        let crlf = Data("\r\n".utf8)

        for part in parts where part.enabled && !part.name.isEmpty {
            body.append(Data("--\(boundary)\r\n".utf8))

            switch part.kind {
            case .text:
                body.append(Data("Content-Disposition: form-data; name=\"\(escapeFormDataValue(part.name))\"\r\n".utf8))
                if let ct = part.contentType, !ct.isEmpty {
                    body.append(Data("Content-Type: \(ct)\r\n".utf8))
                }
                body.append(crlf)
                body.append(Data(part.textValue.utf8))
                body.append(crlf)

            case .file:
                guard let urlString = part.fileURL,
                      let fileURL = URL(string: urlString),
                      fileURL.isFileURL else {
                    throw DraftValidationError.multipartMissingFile(name: part.name)
                }
                let data: Data
                do {
                    data = try Data(contentsOf: fileURL)
                } catch {
                    throw DraftValidationError.multipartFileReadFailed(
                        name: part.name, underlying: error.localizedDescription
                    )
                }
                let filename = part.fileName?.nilIfEmpty ?? fileURL.lastPathComponent
                let ct = part.contentType?.nilIfEmpty ?? fileURL.mimeType
                body.append(Data("Content-Disposition: form-data; name=\"\(escapeFormDataValue(part.name))\"; filename=\"\(escapeFormDataValue(filename))\"\r\n".utf8))
                body.append(Data("Content-Type: \(ct)\r\n".utf8))
                body.append(crlf)
                body.append(data)
                body.append(crlf)
            }
        }

        body.append(Data("--\(boundary)--\r\n".utf8))
        return (body, "multipart/form-data; boundary=\(boundary)")
    }

    /// Escape per RFC 7578 §4.2 — CR/LF/quote in form-data field names and filenames.
    private static func escapeFormDataValue(_ s: String) -> String {
        s.replacingOccurrences(of: "\r", with: "")
         .replacingOccurrences(of: "\n", with: "")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
