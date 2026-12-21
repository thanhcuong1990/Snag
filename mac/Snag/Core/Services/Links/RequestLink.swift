import Foundation

/// `snag://request/<id>`: opens a captured request in Snag.
enum RequestLink {

    nonisolated static let host = "request"

    nonisolated static func url(for id: String) -> URL {
        var components = URLComponents()
        components.scheme = "snag"
        components.host = host
        components.path = "/" + id
        guard let url = components.url else {
            preconditionFailure("A request id always forms a valid URL path.")
        }
        return url
    }

    enum ParseError: Error, Equatable, LocalizedError {
        case notARequestLink
        case missingId

        var errorDescription: String? {
            switch self {
            case .notARequestLink: "This is not a snag://request/ link."
            case .missingId: "The link names no request. Use snag://request/<id>."
            }
        }
    }

    nonisolated static func id(from url: URL) throws(ParseError) -> String {
        guard url.scheme?.lowercased() == "snag", url.host?.lowercased() == host else {
            throw .notARequestLink
        }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 1 else { throw .missingId }
        return String(parts[0])
    }
}
