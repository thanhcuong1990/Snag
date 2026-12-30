import Foundation

/// Which header, query, form and JSON names hold secrets. Names compare lowercased, without
/// punctuation or a leading `X-`, so `X-Session-Id`, `session_id` and `sessionId` are the same name.
struct SecretRules: Equatable, Sendable {

    nonisolated static let exactNames: Set<String> = [
        "authorization", "proxyauthorization", "cookie", "setcookie", "auth",
        "session", "sessionid", "deviceid", "sid", "sig", "pwd", "pin", "otp",
    ]
    nonisolated static let nameFragments = [
        "token", "secret", "password", "passwd", "passcode", "apikey", "signature", "privatekey",
    ]

    /// Names the user added, normalized.
    let extraNames: Set<String>

    nonisolated init(extraNames: [String] = []) {
        self.extraNames = Set(extraNames.map(Self.normalize).filter { !$0.isEmpty })
    }

    nonisolated static func normalize(_ name: String) -> String {
        var name = Substring(name.lowercased())
        if name.hasPrefix("x-") || name.hasPrefix("x_") { name = name.dropFirst(2) }
        return String(String.UnicodeScalarView(name.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
    }

    nonisolated func isSecret(_ name: String) -> Bool {
        let normalized = Self.normalize(name)
        guard !normalized.isEmpty else { return false }
        return Self.exactNames.contains(normalized) || extraNames.contains(normalized)
            || Self.nameFragments.contains { normalized.contains($0) }
    }
}

/// Replaces secret values in what Snag shows or hands out, keeping enough to tell values apart.
enum SecretMasking {

    nonisolated static let dots = "••••••••"
    /// Bodies larger than this are shown as captured.
    nonisolated static let maxBodyBytes = 2 * 1_048_576

    private nonisolated static let authSchemes: Set<String> = [
        "bearer", "basic", "digest", "token", "apikey", "oauth", "negotiate", "hawk", "aws4-hmac-sha256",
    ]

    /// `Bearer eyJhbGciOi…a1b2` becomes `Bearer ••••••••a1b2`. Short values keep no characters.
    nonisolated static func maskValue(_ value: String) -> String {
        guard !value.isEmpty else { return value }
        var scheme = ""
        var secret = Substring(value)
        if let space = value.firstIndex(of: " ") {
            let first = value[..<space]
            if authSchemes.contains(first.lowercased()) {
                scheme = first + " "
                secret = value[value.index(after: space)...]
            }
        }
        let tail = secret.count >= 16 ? String(secret.suffix(4)) : ""
        return scheme + dots + tail
    }

    nonisolated static func maskHeaders(_ headers: [String: String]?, rules: SecretRules) -> [String: String]? {
        headers?.reduce(into: [:]) { result, header in
            result[header.key] = maskHeader(name: header.key, value: header.value, rules: rules)
        }
    }

    nonisolated static func maskHeader(name: String, value: String, rules: SecretRules) -> String {
        switch SecretRules.normalize(name) {
        case "cookie", "setcookie": return maskCookies(value)
        case "location", "referer", "contentlocation": return maskURL(value, rules: rules)
        default: return rules.isSecret(name) ? maskValue(value) : value
        }
    }

    private nonisolated static let cookieAttributes: Set<String> = [
        "path", "domain", "expires", "maxage", "samesite", "priority",
    ]
    private nonisolated static let cookiePair = try! NSRegularExpression(
        pattern: #"(^|[;,])(\s*)([^;,=\s]+)=([^;]*?)(?=;|$|,\s*[^;,=\s]+=)"#)

    /// Masks every cookie value and keeps cookie names and attributes such as `Path` and `Expires`.
    /// Handles several `Set-Cookie` values joined with commas.
    nonisolated static func maskCookies(_ value: String) -> String {
        replacing(cookiePair, in: value) { match, text in
            let name = text.substring(with: match.range(at: 3))
            guard !cookieAttributes.contains(SecretRules.normalize(name)) else { return nil }
            let value = text.substring(with: match.range(at: 4))
            return text.substring(with: match.range(at: 1)) + text.substring(with: match.range(at: 2))
                + name + "=" + maskValue(value)
        }
    }

    private nonisolated static let userInfoPassword = try! NSRegularExpression(
        pattern: #"^([A-Za-z][A-Za-z0-9+.\-]*://[^/?#@:]*:)([^/?#@]+)@"#)

    /// Masks a password in the user info and secret query or fragment parameters.
    nonisolated static func maskURL(_ url: String, rules: SecretRules) -> String {
        let withoutPassword = replacing(userInfoPassword, in: url) { match, text in
            text.substring(with: match.range(at: 1)) + dots + "@"
        }
        guard let queryStart = withoutPassword.firstIndex(where: { $0 == "?" || $0 == "#" }) else {
            return withoutPassword
        }
        var result = String(withoutPassword[..<queryStart])
        var rest = withoutPassword[queryStart...]
        if rest.first == "?" {
            let fragmentStart = rest.firstIndex(of: "#") ?? rest.endIndex
            result += "?" + maskPairs(String(rest[rest.index(after: rest.startIndex)..<fragmentStart]), rules: rules)
            rest = rest[fragmentStart...]
        }
        if rest.first == "#" {
            result += "#" + maskPairs(String(rest.dropFirst()), rules: rules)
        }
        return result
    }

    nonisolated static let encodedDots = String(repeating: "%E2%80%A2", count: dots.count)

    /// The URL as `URL` normalizes it, or nil when it is not one. Dots are encoded for parsing only:
    /// given a character it must encode, `URL` also encodes every `%` again.
    nonisolated static func normalizedURL(_ url: String) -> String? {
        URL(string: url.replacingOccurrences(of: dots, with: encodedDots))?
            .absoluteString.replacingOccurrences(of: encodedDots, with: dots)
    }

    /// Masks secret values in `a=1&token=x`, as in a query string or a form body.
    nonisolated static func maskPairs(_ text: String, rules: SecretRules) -> String {
        text.split(separator: "&", omittingEmptySubsequences: false).map { pair in
            guard let equals = pair.firstIndex(of: "=") else { return String(pair) }
            let name = String(pair[..<equals])
            let decoded = name.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? name
            guard rules.isSecret(decoded) else { return String(pair) }
            return name + "=" + maskValue(String(pair[pair.index(after: equals)...]))
        }.joined(separator: "&")
    }

    private nonisolated static let jsonMember = try! NSRegularExpression(
        pattern: #""((?:[^"\\]|\\.)*)"(\s*:\s*)("(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"#)

    private nonisolated static let jsonURLPassword = try! NSRegularExpression(
        pattern: #"(:(?://|\\/\\/)[^/?#@:\s"\\]*:)[^/?#@\s"\\]+@"#)

    /// Masks string and number values of secret keys and passwords in URLs, keeping the text's layout.
    nonisolated static func maskJSON(_ text: String, rules: SecretRules) -> String {
        let withoutPasswords = replacing(jsonURLPassword, in: text) { match, source in
            source.substring(with: match.range(at: 1)) + dots + "@"
        }
        return replacing(jsonMember, in: withoutPasswords) { match, source in
            let key = source.substring(with: match.range(at: 1))
            guard rules.isSecret(key) else { return nil }
            let value = source.substring(with: match.range(at: 3))
            let masked: String
            if value.hasPrefix("\"") {
                let inner = String(value.dropFirst().dropLast())
                masked = inner.contains("\\") ? dots : maskValue(inner)
            } else {
                masked = dots
            }
            return "\"" + key + "\"" + source.substring(with: match.range(at: 2)) + "\"" + masked + "\""
        }
    }

    /// The body with secrets masked when it is JSON or a URL-encoded form, else unchanged.
    nonisolated static func maskBody(_ base64: String?, contentType: String?, rules: SecretRules) -> String? {
        guard let base64, let data = Data(base64Encoded: base64), data.count <= maxBodyBytes,
              let text = String(data: data, encoding: .utf8) else { return base64 }
        let type = contentType?.lowercased() ?? ""
        let masked: String
        if type.contains("x-www-form-urlencoded") {
            masked = maskPairs(text, rules: rules)
        } else if type.contains("json") || text.first(where: { !$0.isWhitespace }).map({ $0 == "{" || $0 == "[" }) == true {
            masked = maskJSON(text, rules: rules)
        } else {
            return base64
        }
        return masked == text ? base64 : Data(masked.utf8).base64EncodedString()
    }

    private nonisolated static let textURLPassword = try! NSRegularExpression(
        pattern: #"(://[^/?#@:\s]*:)[^/?#@\s]+@"#)
    private nonisolated static let textCookies = try! NSRegularExpression(
        pattern: #"(?i)(?<![A-Z0-9_\-])((?:Set-)?Cookie\\?["']?[ \t]*[:=][ \t]*\\?["']?)([^"'\\\r\n]+)"#)
    /// `textMember` reads `https://a.test/?token=x` as one member named `https`, so queries need their own pass.
    private nonisolated static let textQueryMember = try! NSRegularExpression(
        pattern: #"(?<=[?&#])([^=&#?\s"'\\<>]{1,128}+)=([^&#\s"'\\<>)]++)"#)
    private nonisolated static let textMember = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_\-])([A-Za-z_][A-Za-z0-9_\-]*+)(\\?["']?[ \t]*[:=][ \t]*(?:Optional\()?)"#
            + #"(\\"(?:(?!\\").)*+\\"|"(?:[^"\\]|\\.)*+"|'(?:[^'\\]|\\.)*+'"#
            + #"|(?:(?i:Bearer|Basic|Digest|Token)[ \t]+)?[^\s,;&"'(){}\[\]<>\\]++)"#)
    private nonisolated static let textCredential = try! NSRegularExpression(
        pattern: #"(?i)\b((?:Bearer|Basic)[ \t]+)((?=[A-Z0-9._~+/=\-]*\d|[A-Z0-9._~+/=\-]{20})[A-Z0-9._~+/=\-]{8,})"#)
    private nonisolated static let textJWT = try! NSRegularExpression(
        pattern: #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]*"#)
    private nonisolated static let plainLiterals: Set<String> = ["nil", "null", "none", "undefined", "true", "false"]

    /// Masks secrets written in free text such as a log line: `name=value` and `name: value` pairs,
    /// cookies, URL passwords, Bearer and Basic credentials, and JWTs.
    nonisolated static func maskText(_ text: String, rules: SecretRules) -> String {
        var result = replacing(textURLPassword, in: text) { match, source in
            source.substring(with: match.range(at: 1)) + dots + "@"
        }
        result = replacing(textCookies, in: result) { match, source in
            source.substring(with: match.range(at: 1)) + maskCookies(source.substring(with: match.range(at: 2)))
        }
        result = replacing(textQueryMember, in: result) { match, source in
            let name = source.substring(with: match.range(at: 1))
            guard rules.isSecret(name.removingPercentEncoding ?? name) else { return nil }
            return name + "=" + maskValue(source.substring(with: match.range(at: 2)))
        }
        result = replacing(textMember, in: result) { match, source in
            guard rules.isSecret(source.substring(with: match.range(at: 1))) else { return nil }
            let value = source.substring(with: match.range(at: 3))
            guard !value.contains(dots), !plainLiterals.contains(value.lowercased()) else { return nil }
            return source.substring(with: match.range(at: 1)) + source.substring(with: match.range(at: 2))
                + maskQuoted(value)
        }
        result = replacing(textCredential, in: result) { match, source in
            source.substring(with: match.range(at: 1)) + maskValue(source.substring(with: match.range(at: 2)))
        }
        return replacing(textJWT, in: result) { match, source in
            maskValue(source.substring(with: match.range))
        }
    }

    /// Masks a value and keeps the quotes around it.
    private nonisolated static func maskQuoted(_ value: String) -> String {
        guard let quote = ["\\\"", "\"", "'"].first(where: { value.hasPrefix($0) }) else { return maskValue(value) }
        let inner = String(value.dropFirst(quote.count).dropLast(quote.count))
        return quote + (inner.contains("\\") ? dots : maskValue(inner)) + quote
    }

    /// Rebuilds `text`, swapping each match for what `replacement` returns. Nil keeps the match.
    private nonisolated static func replacing(
        _ expression: NSRegularExpression, in text: String,
        _ replacement: (NSTextCheckingResult, NSString) -> String?
    ) -> String {
        let source = text as NSString
        var result = ""
        var cursor = 0
        for match in expression.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard let swapped = replacement(match, source) else { continue }
            result += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += swapped
            cursor = match.range.location + match.range.length
        }
        guard cursor > 0 else { return text }
        return result + source.substring(from: cursor)
    }
}

extension SnagRequestInfo {

    /// A copy with secrets masked in the URL, headers, bodies and error. Byte counts stay those of the captured bodies.
    nonisolated func masked(_ rules: SecretRules) -> SnagRequestInfo {
        SnagRequestInfo(
            url: url.map { SecretMasking.maskURL($0, rules: rules) },
            requestHeaders: SecretMasking.maskHeaders(requestHeaders, rules: rules),
            requestBody: SecretMasking.maskBody(requestBody, contentType: requestContentType, rules: rules),
            requestMethod: requestMethod,
            responseHeaders: SecretMasking.maskHeaders(responseHeaders, rules: rules),
            responseData: SecretMasking.maskBody(responseData, contentType: responseContentType, rules: rules),
            statusCode: statusCode,
            startDate: startDate,
            endDate: endDate,
            responseBodyTruncated: responseBodyTruncated,
            mockId: mockId,
            simulated: simulated,
            resentFrom: resentFrom,
            error: error.map { SecretMasking.maskText($0, rules: rules) },
            caller: caller,
            timing: timing?.map { $0.masked(rules) },
            requestBodyByteCount: requestBodyByteCount,
            responseDataByteCount: responseDataByteCount)
    }
}
