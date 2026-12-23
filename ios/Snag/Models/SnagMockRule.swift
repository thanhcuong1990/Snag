import Foundation

/// A response the desktop app wants returned instead of asking the server.
struct SnagMockRule: Codable, Equatable, Sendable {
    var id: String
    /// Nil matches every method.
    var method: String?
    /// A full URL. `*` matches any text, and a pattern without `?` ignores the query.
    var url: String
    var statusCode: Int
    var headers: [String: String]
    var body: Data
    var delayMs: Int

    func matches(method requestMethod: String?, url requestURL: String) -> Bool {
        if let method, method.caseInsensitiveCompare(requestMethod ?? "GET") != .orderedSame { return false }
        return Self.matches(pattern: url, url: requestURL)
    }

    /// Whether `requestURL` matches `pattern`, which follows the rules of `url`.
    static func matches(pattern: String, url requestURL: String) -> Bool {
        var target = requestURL.prefix { $0 != "#" }
        if !pattern.contains("?") { target = target.prefix { $0 != "?" } }
        return glob(Array(pattern.lowercased().utf8), Array(target.lowercased().utf8))
    }

    /// Whether `text` matches `pattern`, where `*` stands for any run of bytes.
    private static func glob(_ pattern: [UInt8], _ text: [UInt8]) -> Bool {
        let star = UInt8(ascii: "*")
        var p = 0, t = 0
        var retry: (pattern: Int, text: Int)?
        while t < text.count {
            if p < pattern.count, pattern[p] == star {
                retry = (p + 1, t)
                p += 1
            } else if p < pattern.count, pattern[p] == text[t] {
                p += 1
                t += 1
            } else if let last = retry {
                retry = (last.pattern, last.text + 1)
                p = last.pattern
                t = last.text + 1
            } else {
                return false
            }
        }
        return pattern[p...].allSatisfy { $0 == star }
    }
}
