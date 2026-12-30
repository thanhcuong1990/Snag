import Foundation

/// Writes captured requests, their responses and their timing as an HTTP Archive (HAR 1.2) file.
enum CapturedHARExporter {

    struct Call: Sendable {
        let info: SnagRequestInfo
        let startedAt: Date
    }

    /// Writes one request at a time, because the bodies together can be larger than memory allows.
    /// `rules` nil writes secrets as captured.
    static func write(_ calls: [Call], to url: URL, rules: SecretRules?, appVersion: String?) throws {
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let draft = folder.appendingPathComponent(url.lastPathComponent)
        try Data().write(to: draft)
        let file = try FileHandle(forWritingTo: draft)
        do {
            let creator = try json(["name": "Snag", "version": appVersion ?? ""])
            try file.write(contentsOf: Data(#"{"log":{"version":"1.2","creator":"#.utf8) + creator + Data(#","pages":[],"entries":["#.utf8))
            for (index, call) in calls.sorted(by: { $0.startedAt < $1.startedAt }).enumerated() {
                try autoreleasepool {
                    let entry = try json(entry(rules.map(call.info.masked) ?? call.info, startedAt: call.startedAt))
                    try file.write(contentsOf: Data((index == 0 ? "\n" : ",\n").utf8) + entry)
                }
            }
            try file.write(contentsOf: Data("\n]}}\n".utf8))
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: draft)
    }

    private static func json(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: - Entry

    static func entry(_ info: SnagRequestInfo, startedAt: Date) -> [String: Any] {
        let (timings, time, comment) = timings(info)
        var entry: [String: Any] = [
            "startedDateTime": startedAt.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
            "time": time,
            "request": request(info),
            "response": response(info),
            "cache": [String: Any](),
            "timings": timings,
        ]
        let notes = [
            comment,
            info.mockId == nil ? nil : "Snag returned this response, not the server.",
            info.simulated.map { "Test condition in Snag: \($0.replacing("_", with: " "))." },
            info.resentFrom == nil ? nil : "Snag sent this request from the Mac, not the app.",
        ].compactMap { $0 }
        if !notes.isEmpty { entry["comment"] = notes.joined(separator: " ") }
        return entry
    }

    private static func request(_ info: SnagRequestInfo) -> [String: Any] {
        let url = info.url ?? ""
        var request: [String: Any] = [
            "method": info.requestMethod?.rawValue ?? "GET",
            "url": url,
            "httpVersion": "unknown",
            "cookies": [[String: Any]](),
            "headers": headers(info.requestHeaders),
            "queryString": RequestDraftData.parseQueryItems(from: url).map { ["name": $0.key, "value": $0.value] },
            "headersSize": -1,
            "bodySize": info.requestBodyByteCount,
        ]
        if let body = info.requestBodyData, !body.isEmpty {
            request["postData"] = ["mimeType": info.requestContentType ?? ""].merging(text(body)) { $1 }
        }
        return request
    }

    private static func response(_ info: SnagRequestInfo) -> [String: Any] {
        let type = info.responseContentType ?? ""
        var content: [String: Any] = ["size": info.responseDataByteCount, "mimeType": type]
        if type.hasPrefix("video/") || type.hasPrefix("audio/") {
            content["comment"] = "Snag leaves out video and audio."
        } else if let body = info.responseBodyData, !body.isEmpty {
            content.merge(text(body)) { $1 }
            if info.isResponseBodyIncomplete { content["comment"] = "Only the start was captured." }
        }
        let status = info.statusCode.flatMap { Int($0) } ?? 0
        var response: [String: Any] = [
            "status": status,
            "statusText": status == 0 ? "" : HTTPURLResponse.localizedString(forStatusCode: status),
            "httpVersion": "unknown",
            "cookies": [[String: Any]](),
            "headers": headers(info.responseHeaders),
            "content": content,
            "redirectURL": info.responseHeader("location") ?? "",
            "headersSize": -1,
            "bodySize": -1,
        ]
        // Chrome's name for it. Readers that do not know it skip fields with an underscore.
        if let error = info.error { response["_error"] = error }
        return response
    }

    private static func headers(_ headers: [String: String]?) -> [[String: String]] {
        (headers ?? [:]).sorted { $0.key.lowercased() < $1.key.lowercased() }.map { ["name": $0.key, "value": $0.value] }
    }

    private static func text(_ body: Data) -> [String: String] {
        String(data: body, encoding: .utf8).map { ["text": $0] } ?? ["text": body.base64EncodedString(), "encoding": "base64"]
    }

    // MARK: - Timing

    /// HAR wants the parts to add up to the whole, and -1 for a part the request did not go through.
    private static func timings(_ info: SnagRequestInfo) -> (parts: [String: Double], time: Double, comment: String?) {
        let total = (info.duration ?? 0) * 1_000
        var parts: [String: Double] = ["blocked": -1, "dns": -1, "connect": -1, "ssl": -1, "send": 0, "wait": 0, "receive": 0]
        guard let timing = info.timing else {
            parts["wait"] = total
            return (parts, total, total > 0 ? "The device did not measure the phases, so all of the time is in wait." : nil)
        }
        if timing.contains(where: { $0.fromCache == true }) {
            parts["receive"] = total
            return (parts, total, "The response came from the device's cache.")
        }
        let phases = timing.flatMap(\.phases)
        func sum(_ names: String...) -> Double? {
            let found = phases.filter { names.contains($0.name) }
            return found.isEmpty ? nil : found.reduce(0) { $0 + $1.milliseconds }
        }
        parts["dns"] = sum("dns") ?? -1
        // The time for TLS counts in both.
        parts["connect"] = sum("connect", "tls") ?? -1
        parts["ssl"] = sum("tls") ?? -1
        parts["send"] = sum("request") ?? 0
        parts["wait"] = sum("waiting") ?? 0
        parts["receive"] = sum("download") ?? 0
        let used = ["dns", "connect", "send", "wait", "receive"].reduce(0) { $0 + max(0, parts[$1] ?? 0) }
        // What is left between the phases is time the request stood still.
        let blocked = max(sum("queued") ?? 0, total - used)
        if blocked > 0 { parts["blocked"] = blocked }
        return (parts, used + max(0, blocked), nil)
    }
}
