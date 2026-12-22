import Foundation

/// What to look for in captured requests. `url:text` looks in the URL only.
struct RequestSearchTerm: Equatable, Sendable {

    enum Scope: Equatable, Sendable {
        case everywhere
        case url
    }

    let text: String
    let scope: Scope

    nonisolated static let urlPrefix = "url:"

    /// Nil when `raw` holds no text to search for.
    nonisolated static func parse(_ raw: String) -> RequestSearchTerm? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix(urlPrefix) {
            let text = trimmed.dropFirst(urlPrefix.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : RequestSearchTerm(text: text, scope: .url)
        }
        return trimmed.isEmpty ? nil : RequestSearchTerm(text: trimmed, scope: .everywhere)
    }
}

/// Case-insensitive matching over a request's URL, method, status, error, headers and text bodies.
enum RequestSearch {

    /// Bodies larger than this are not searched.
    nonisolated static let maxBodyBytes = 1_048_576

    nonisolated static func matches(
        _ info: SnagRequestInfo, _ term: RequestSearchTerm, bodies: () -> [String]
    ) -> Bool {
        if contains(info.url, term.text) { return true }
        guard term.scope == .everywhere else { return false }
        if contains(info.requestMethod?.rawValue, term.text) || contains(info.statusCode, term.text)
            || contains(info.error, term.text) {
            return true
        }
        for headers in [info.requestHeaders, info.responseHeaders] {
            for (name, value) in headers ?? [:] where contains(name, term.text) || contains(value, term.text) {
                return true
            }
        }
        return bodies().contains { contains($0, term.text) }
    }

    /// The request and response bodies that are valid UTF-8 and within `maxBodyBytes`.
    nonisolated static func bodyTexts(of info: SnagRequestInfo) -> [String] {
        [info.requestBody, info.responseData].compactMap { encoded in
            guard let encoded, encoded.count / 4 * 3 <= maxBodyBytes,
                  let data = Data(base64Encoded: encoded) else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }

    private nonisolated static func contains(_ haystack: String?, _ needle: String) -> Bool {
        haystack?.range(of: needle, options: .caseInsensitive) != nil
    }
}

extension SnagPacket {

    /// Body texts decoded once per `requestInfo`.
    func searchableBodies() -> [String] {
        guard let info = requestInfo else { return [] }
        if let cached = bodyTextCache, cached.source === info { return cached.texts }
        let texts = RequestSearch.bodyTexts(of: info)
        bodyTextCache = (info, texts)
        return texts
    }

    func matches(_ term: RequestSearchTerm) -> Bool {
        guard let info = requestInfo else { return false }
        return RequestSearch.matches(info, term, bodies: searchableBodies)
    }
}
