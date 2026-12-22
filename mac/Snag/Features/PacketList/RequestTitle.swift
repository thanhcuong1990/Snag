import Foundation

/// What tells one request from another: its path, or the file name for a media file.
struct RequestTitle: Equatable {
    let name: String
    let host: String
    let parameterCount: Int

    /// The host and how many query parameters there are. Their values are in the Query tab.
    var detail: String {
        let parameters = parameterCount == 1 ? "1 param".localized : String(format: "%d params".localized, parameterCount)
        return [host, parameterCount > 0 ? parameters : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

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
        self.host = String(host)
        parameterCount = query.split(separator: "&").count
    }
}
