import Foundation

/// What tells one request from another: its path, or the file name for a media file.
struct RequestTitle: Equatable {
    let name: String
    /// The host, then the query.
    let detail: String

    /// `url` may hold masked values, which are not valid in a URL.
    init(url: String) {
        var rest = Substring(url)
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        if let fragment = rest.firstIndex(of: "#") { rest = rest[..<fragment] }
        let query = rest.firstIndex(of: "?").map { rest[rest.index(after: $0)...] } ?? ""
        rest = rest.prefix { $0 != "?" }
        let host = rest.prefix { $0 != "/" }
        let path = rest.dropFirst(host.count)

        func decoded(_ text: Substring) -> String { String(text).removingPercentEncoding ?? String(text) }
        let file = path.split(separator: "/").last
        if let file, RequestKind.isMedia(path: path) {
            name = decoded(file)
        } else {
            name = path.isEmpty ? "/" : decoded(path)
        }
        detail = [String(host), query.split(separator: "&").map(decoded).joined(separator: " ")]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
