import Foundation

/// A function of the app that led to a request.
struct CallSite: Encodable, Hashable, Sendable {

    /// Such as `CartRepository.load`.
    let name: String
    /// The Swift module or Kotlin package.
    let module: String?
    /// Such as `CartRepository.kt:57`. iOS does not report it.
    let line: String?

    var title: String { line.map { "\(name) (\($0))" } ?? name }

    /// Libraries whose functions only pass a request on.
    private static let networkLibraries: Set<String> = [
        "Alamofire", "AlamofireImage", "Moya", "Apollo", "ApolloAPI", "Kingfisher", "SDWebImage", "Nuke", "Get",
        "com.apollographql.apollo", "com.apollographql.apollo3", "com.bumptech.glide", "coil", "coil3", "io.ktor", "com.squareup.picasso",
    ]

    /// The app's functions behind `caller`, innermost first, without what the compiler added.
    static func all(_ caller: [String]?) -> [CallSite] {
        (caller ?? []).compactMap { $0.hasPrefix("$s") ? swift($0) : other($0) }.reduce(into: []) { sites, site in
            // One function can show up again for its closures and each of its `await`s.
            if sites.last?.name != site.name || sites.last?.module != site.module { sites.append(site) }
        }
    }

    /// The first one that is not a networking library, or the first when all are.
    static func main(_ caller: [String]?) -> CallSite? {
        let sites = all(caller)
        return sites.first { site in
            site.module.map { module in !networkLibraries.contains { module == $0 || module.hasPrefix($0 + ".") } } ?? true
        } ?? sites.first
    }

    // MARK: - Swift

    private static let addressThunks = ["reabstraction thunk", "thunk for", "partial apply", "protocol witness for", "static __debug", "$main"]

    private static func swift(_ symbol: String) -> CallSite? {
        guard var text = demangle(symbol) else { return cut(symbol) }
        // `(1) await resume partial function for App.Cart.load() async -> ()`
        if let range = text.range(of: "partial function for ") { text = String(text[range.upperBound...]) }
        while let prefix = ["merged ", "@objc ", "static ", "partial apply forwarder for "].first(where: text.hasPrefix) {
            text = String(text.dropFirst(prefix.count))
        }
        for kind in ["specialization <", "specialization of "] {
            if text.prefix(60).contains(kind), let range = text.range(of: "> of ") ?? text.range(of: " of ") {
                text = String(text[range.upperBound...])
            }
        }
        // `closure #1 () -> () in closure #2 … in App.Cart.load()`
        while text.hasPrefix("closure #") || text.hasPrefix("implicit closure #") {
            guard let inner = afterTopLevelIn(text) else { return nil }
            text = inner
        }
        if text.hasPrefix("static ") { text = String(text.dropFirst("static ".count)) }
        guard !addressThunks.contains(where: text.contains) else { return nil }
        text = text.replacing(/\((\w+) in _[0-9A-F]+\)/) { String($0.output.1) }

        var module: Substring?
        if let match = text.prefixMatch(of: /\(extension in (\w+)\):/) {
            module = match.output.1
            text = String(text[match.range.upperBound...])
        }
        text = withoutGenerics(text)
        let path = text.prefix { $0 != "(" && $0 != " " }.split(separator: ".")
        guard path.count > 1, let first = path.first else { return nil }
        var names = path.dropFirst()
        while names.count > 1, let last = names.last, ["getter", "setter", "modify", "read"].contains(String(last)) { names.removeLast() }
        guard names.last != "$main", names.last != "main" else { return nil }
        let owner = String(module ?? first)
        // The compiler puts copies of generic functions from the standard library into the app.
        return owner == "Swift" || owner == "_Concurrency" ? nil : CallSite(name: names.joined(separator: "."), module: owner, line: nil)
    }

    /// The names a symbol starts with, for one the device cut off because it was too long: `$s4Shop4CartV4bodyQrvg7Swift…`
    private static func cut(_ symbol: String) -> CallSite? {
        var rest = symbol.dropFirst(2)
        var names: [String] = []
        while let match = rest.prefixMatch(of: /([1-9][0-9]*)/), let length = Int(match.output.1) {
            let name = rest[match.range.upperBound...].prefix(length)
            guard name.count == length else { break }
            names.append(String(name))
            rest = rest[name.endIndex...]
            guard let kind = rest.first, "VCO".contains(kind) else { if names.count > 1 { break } else { continue } }
            rest = rest.dropFirst()
        }
        guard names.count > 1 else { return nil }
        return CallSite(name: names.dropFirst().joined(separator: "."), module: names[0], line: nil)
    }

    /// What follows the first ` in ` outside of brackets.
    private static func afterTopLevelIn(_ text: String) -> String? {
        var depth = 0
        var index = text.startIndex
        while index < text.endIndex {
            switch text[index] {
            case "(", "<", "[": depth += 1
            case ")", "]": depth -= 1
            case ">" where index > text.startIndex && text[text.index(before: index)] != "-": depth -= 1
            case " " where depth == 0 && text[index...].hasPrefix(" in "): return String(text[text.index(index, offsetBy: 4)...])
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func withoutGenerics(_ text: String) -> String {
        var depth = 0
        var result = ""
        var last: Character?
        for character in text {
            if character == "<" { depth += 1 }
            if depth == 0 { result.append(character) }
            if character == ">", last != "-" { depth = max(0, depth - 1) }
            last = character
        }
        return result
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?

    private static let swiftDemangle: Demangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle").map {
        unsafeBitCast($0, to: Demangle.self)
    }

    static func demangle(_ symbol: String) -> String? {
        guard let text = swiftDemangle?(symbol, symbol.utf8.count, nil, nil, 0) else { return nil }
        defer { free(text) }
        let name = String(cString: text)
        // It repeats a symbol it cannot read.
        return name == symbol ? nil : name
    }

    // MARK: - Objective-C, C and Kotlin

    private static func other(_ text: String) -> CallSite? {
        if text.hasPrefix("-[") || text.hasPrefix("+[") {
            return text.hasPrefix("-[RCT") || text.hasPrefix("+[RCT") ? nil : CallSite(name: text, module: nil, line: nil)
        }
        // `com.shop.CartRepository$load$2.invokeSuspend(CartRepository.kt:57)`
        let path = text.prefix { $0 != "(" }.split(separator: ".")
        guard path.count > 1, let method = path.last else { return nil }
        let place = text.dropFirst(text.prefix { $0 != "(" }.count).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
        // The parts after a `$` are the function a lambda is in, and numbers.
        let parts = path[path.count - 2].split(separator: "$").filter { Int($0) == nil }
        guard let type = parts.first else { return nil }
        let inner = parts.dropFirst().filter { !$0.hasPrefix("lambda") && $0 != "Companion" && !$0.hasPrefix("ExternalSynthetic") }
        let isLambda = ["invoke", "invokeSuspend", "run", "call", "emit"].contains(String(method)) && !inner.isEmpty
        let function = method.hasPrefix("access$") ? method.dropFirst("access$".count) : method.prefix { $0 != "$" && $0 != "-" }
        let names = [type] + inner + (isLambda ? [] : [function])
        return CallSite(
            name: names.joined(separator: "."), module: path.count > 2 ? path.dropLast(2).joined(separator: ".") : nil,
            line: place.contains(":") ? place : nil)
    }
}
