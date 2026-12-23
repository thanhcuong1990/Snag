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

    nonisolated static func matches(_ info: SnagRequestInfo, _ term: RequestSearchTerm) -> Bool {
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
        return isSearchable(info.requestBodyByteCount) && contains(info.requestBodyData, term.text)
            || isSearchable(info.responseDataByteCount) && contains(info.responseBodyData, term.text)
    }

    private nonisolated static func isSearchable(_ byteCount: Int) -> Bool { (1...maxBodyBytes).contains(byteCount) }

    private nonisolated static func contains(_ haystack: String?, _ needle: String) -> Bool {
        haystack?.range(of: needle, options: .caseInsensitive) != nil
    }

    /// Whether `body` is valid UTF-8 and contains `needle`.
    private nonisolated static func contains(_ body: Data?, _ needle: String) -> Bool {
        guard let body else { return false }
        // Comparing bytes is many times faster than comparing text, and the same for an ASCII needle.
        guard needle.utf8.allSatisfy({ $0 < 0x80 }) else { return contains(String(data: body, encoding: .utf8), needle) }
        return containsASCII(body, Array(needle.utf8)) && String(data: body, encoding: .utf8) != nil
    }

    private nonisolated static func containsASCII(_ body: Data, _ needle: [UInt8]) -> Bool {
        let needle = needle.map(lowercased)
        guard let first = needle.first, body.count >= needle.count else { return false }
        return body.withUnsafeBytes { bytes in
            needle.withUnsafeBufferPointer { needle in
                for start in 0...(bytes.count - needle.count) where lowercased(bytes[start]) == first {
                    var length = 1
                    while length < needle.count, lowercased(bytes[start + length]) == needle[length] { length += 1 }
                    if length == needle.count { return true }
                }
                return false
            }
        }
    }

    @inline(__always)
    private nonisolated static func lowercased(_ byte: UInt8) -> UInt8 {
        byte &- 0x41 < 26 ? byte | 0x20 : byte
    }
}

extension SnagPacket {

    /// Remembers the answer for the last term, because the list asks again on every refresh.
    func matches(_ term: RequestSearchTerm) -> Bool {
        guard let info = requestInfo else { return false }
        if let searchCache, searchCache.source === info, searchCache.term == term { return searchCache.matches }
        let matches = RequestSearch.matches(info, term)
        searchCache = (info, term, matches)
        return matches
    }
}
