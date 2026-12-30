import Foundation

/// A captured request as Markdown to paste into a chat with an assistant.
/// Secrets are masked by `rules`, and each body is cut to `maxBodyCharacters`.
enum RequestBrief {

    nonisolated static let maxBodyCharacters = 8_000

    nonisolated static func markdown(
        info: SnagRequestInfo,
        id: String,
        startedAt: Date,
        now: Date,
        app: String?,
        bundleId: String?,
        device: String?,
        slowdown: Slowdown? = nil,
        rules: SecretRules
    ) -> String {
        let info = info.masked(rules)
        var lines: [String] = []
        let method = info.requestMethod?.rawValue ?? "REQUEST"
        lines.append("## \(method) \(info.url ?? "(no URL)")")
        lines.append("")
        lines.append("- Status: \(status(of: info, startedAt: startedAt, now: now))")
        if let error = info.error { lines.append("- Error: \(error)") }
        if info.resentFrom != nil { lines.append("- Resent: Snag sent this request from the Mac, not the app") }
        if info.mockId != nil { lines.append("- Mocked: Snag returned this response, not the server") }
        if let simulated = info.simulated { lines.append("- Test condition in Snag: \(simulated.replacing("_", with: " "))") }
        lines.append("- Started: \(startedAt.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)))")
        if let start = info.startDate, let end = info.endDate {
            lines.append("- Duration: \(Int((end.timeIntervalSince(start) * 1_000).rounded())) ms")
        }
        if let slowdown { lines.append("- Slow: \(slowdown.text)") }
        for timing in info.timing ?? [] {
            lines.append("- Timing\(timing.url.map { " of \($0)" } ?? ""): \(timing.summary)")
        }
        if let source = source(app: app, bundleId: bundleId, device: device) {
            lines.append("- From: \(source)")
        }
        let callers = CallSite.all(info.caller)
        if !callers.isEmpty { lines.append("- Sent by, innermost first: \(callers.map { "`\($0.title)`" }.joined(separator: " ← "))") }
        lines.append("- Snag link: \(RequestLink.url(for: id).absoluteString)")

        appendHeaders("Request headers", info.requestHeaders, to: &lines)
        appendBody("Request body", info.requestBody, contentType: info.requestContentType, to: &lines)
        appendHeaders("Response headers", info.responseHeaders, to: &lines)
        appendBody("Response body", info.responseData, contentType: info.responseContentType, to: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Parts

    private nonisolated static func status(of info: SnagRequestInfo, startedAt: Date, now: Date) -> String {
        if info.hasTimedOut(startedAt: startedAt, now: now) {
            return "timed out (no response after \(Int(SnagRequestInfo.responseTimeout)) s)"
        }
        if info.isAwaitingResponse { return "pending" }
        let code = info.statusCode ?? ""
        return info.failedWithoutResponse ? "ERR (the request failed before a response arrived)" : code
    }

    private nonisolated static func source(app: String?, bundleId: String?, device: String?) -> String? {
        let appText: String? = switch (app, bundleId) {
        case let (app?, bundle?): "\(app) (\(bundle))"
        case let (app?, nil): app
        case let (nil, bundle?): bundle
        case (nil, nil): nil
        }
        switch (appText, device) {
        case let (appText?, device?): return "\(appText) on \(device)"
        case let (appText?, nil): return appText
        case let (nil, device?): return device
        case (nil, nil): return nil
        }
    }

    private nonisolated static func appendHeaders(_ title: String, _ headers: [String: String]?, to lines: inout [String]) {
        guard let headers, !headers.isEmpty else { return }
        lines.append("")
        lines.append("### \(title)")
        lines.append("")
        let text = headers.keys.sorted { $0.lowercased() < $1.lowercased() }
            .map { name in "\(name): \(headers[name] ?? "")" }
            .joined(separator: "\n")
        lines.append(contentsOf: fenced(text, language: "http"))
    }

    private nonisolated static func appendBody(_ title: String, _ base64: String?, contentType: String?, to lines: inout [String]) {
        guard let base64, !base64.isEmpty else { return }
        lines.append("")
        guard let data = Data(base64Encoded: base64) else {
            lines.append("### \(title)")
            lines.append("")
            lines.append("The device sent a body that is not valid base64.")
            return
        }
        let typeText = contentType.map { "\($0), " } ?? ""
        lines.append("### \(title) (\(typeText)\(data.count) bytes)")
        lines.append("")
        let (text, language) = readable(data)
        guard let text else {
            lines.append("Binary content, not included.")
            return
        }
        let cut = text.count > maxBodyCharacters
        lines.append(contentsOf: fenced(cut ? String(text.prefix(maxBodyCharacters)) : text, language: language))
        if cut {
            lines.append("")
            lines.append("Cut to the first \(maxBodyCharacters) of \(text.count) characters.")
        }
    }

    private nonisolated static func readable(_ data: Data) -> (String?, String) {
        if let object = try? JSONSerialization.boundedObject(with: data, options: [.fragmentsAllowed]),
           JSONSerialization.isValidJSONObject(object),
           let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let text = String(data: pretty, encoding: .utf8) {
            return (text, "json")
        }
        return (String(data: data, encoding: .utf8), "")
    }

    /// Wraps `text` in a fence longer than any backtick run inside it.
    private nonisolated static func fenced(_ text: String, language: String) -> [String] {
        var longest = 0
        var run = 0
        for character in text {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return [fence + language, text, fence]
    }
}

extension SnagPacket {

    @MainActor func brief(now: Date) -> String? {
        guard let info = requestInfo else { return nil }
        let device = clientKey.flatMap { SnagController.shared.knownDevice(clientKey: $0)?.device }
        return RequestBrief.markdown(
            info: info, id: id, startedAt: startedAt, now: now,
            app: project?.projectName, bundleId: project?.bundleId, device: self.device?.deviceName,
            slowdown: EndpointHistory(of: self, in: device?.packets ?? [])?.slowdown,
            rules: SecretVisibility.shared.rules)
    }
}
