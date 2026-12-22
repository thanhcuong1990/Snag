import Foundation

/// The reason a request failed, in words and with the code to look up.
enum SnagRequestError {

    /// The errors reach the injector before URLSession adds a message to them.
    static func describe(_ failure: AnyObject) -> String {
        guard let error = failure as? NSError else { return String(describing: failure) }
        let isNetworkError = [NSURLErrorDomain, kCFErrorDomainCFNetwork as String].contains(error.domain)
        let message = isNetworkError ? message(for: URLError.Code(rawValue: error.code)) : nil
        return "\(message ?? error.localizedDescription) (\(error.domain) \(error.code))"
    }

    private static func message(for code: URLError.Code) -> String? {
        switch code {
        case .cancelled: "Cancelled by the app"
        case .timedOut: "Timed out"
        case .cannotFindHost: "Host not found"
        case .dnsLookupFailed: "DNS lookup failed"
        case .cannotConnectToHost: "Could not connect to the server"
        case .networkConnectionLost: "Connection lost"
        case .notConnectedToInternet: "No internet connection"
        case .dataNotAllowed: "Cellular data is not allowed"
        case .badURL: "Invalid URL"
        case .unsupportedURL: "Unsupported URL"
        case .httpTooManyRedirects: "Too many redirects"
        case .badServerResponse: "Invalid response from the server"
        case .cannotDecodeContentData, .cannotDecodeRawData: "Could not decode the response"
        case .secureConnectionFailed: "TLS connection failed"
        case .serverCertificateUntrusted: "Server certificate is not trusted"
        case .serverCertificateHasBadDate: "Server certificate has expired or has a bad date"
        case .serverCertificateHasUnknownRoot: "Server certificate has an unknown root"
        case .serverCertificateNotYetValid: "Server certificate is not valid yet"
        case .clientCertificateRejected: "Client certificate was rejected"
        case .clientCertificateRequired: "Client certificate is required"
        case .appTransportSecurityRequiresSecureConnection: "Blocked by App Transport Security: use HTTPS"
        default: nil
        }
    }
}
