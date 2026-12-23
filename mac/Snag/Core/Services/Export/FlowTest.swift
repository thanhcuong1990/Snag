import Foundation

/// A recorded run as a unit test: its answers as files, and the code that gives them back without a network.
struct FlowTest: Sendable {

    enum Language: String, CaseIterable, Encodable, Sendable {
        case swift, kotlin

        var title: String {
            switch self {
            case .swift: "Swift (XCTest)"
            case .kotlin: "Kotlin (OkHttp, JUnit)"
            }
        }
    }

    struct File: Equatable, Sendable {
        /// Relative to the exported folder.
        let path: String
        let data: Data
    }

    enum Problem: LocalizedError, Equatable {
        case empty
        case tooMany(Int)

        var errorDescription: String? {
            switch self {
            case .empty: "This run has no finished API request to make a test from.".localized
            case .tooMany(let count): "This run has %1$d requests, and a test takes at most %2$d. Choose a shorter run or only some URLs.".localized(with: count, FlowTest.maxCalls)
            }
        }
    }

    /// One recorded call, with secrets hidden.
    private struct Call {
        let method: String
        let path: String
        /// By name. Nil stands for any value, because it was a secret.
        let query: [(name: String, value: String?)]
        let status: Int
        let headers: [(name: String, value: String)]
        let file: String?
    }

    let files: [File]
    let calls: Int
    /// Requests left out, because they have no complete answer or Snag changed it.
    let skipped: Int

    static let maxCalls = 200
    private static let resources = "recorded-flow"

    init(_ recorded: [RunComparison.Call], language: Language, rules: SecretRules) throws {
        let filter = RunFilter()
        let sent = recorded.map(\.info).filter { filter.includes($0) && $0.requestMethod?.rawValue != "OPTIONS" }
        let answered = sent.filter {
            $0.endDate != nil && $0.error == nil && !$0.isSimulated && !$0.isResponseBodyIncomplete
                && $0.statusCode.flatMap { Int($0) } != nil && $0.url.flatMap { URLComponents(string: $0)?.host } != nil
        }
        guard !answered.isEmpty else { throw Problem.empty }
        guard answered.count <= Self.maxCalls else { throw Problem.tooMany(answered.count) }
        let folder = language == .swift ? "fixtures" : "resources/\(Self.resources)"
        var files: [File] = []
        var calls: [Call] = []
        for info in answered {
            guard let url = info.url.flatMap({ URLComponents(string: $0) }), let status = info.statusCode.flatMap({ Int($0) }) else { continue }
            let masked = info.masked(rules)
            var file: String?
            if let data = masked.responseBodyData, !data.isEmpty {
                let name = String(format: "%03d-", calls.count + 1) + Self.fileName(info, path: url.path)
                file = name
                files.append(File(path: "\(folder)/\(name)", data: data))
            }
            calls.append(Call(
                method: info.requestMethod?.rawValue ?? "GET", path: url.path.isEmpty ? "/" : url.path,
                query: Self.query(url, masked: masked.url.flatMap { URLComponents(string: $0) }), status: status,
                headers: (masked.responseHeaders ?? [:]).filter { Self.isWorthKeeping($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
                file: file))
        }
        func text(_ path: String, _ text: String) -> File { File(path: path, data: Data(text.utf8)) }
        switch language {
        case .swift:
            files += [text("RecordedFlow.swift", FlowTestCode.swift), text("RecordedFlowTests.swift", FlowTestCode.swiftTest(calls.map(Self.swift)))]
        case .kotlin:
            files += [text("RecordedFlow.kt", FlowTestCode.kotlin),
                      text("RecordedFlowTest.kt", FlowTestCode.kotlinTest(calls.map(Self.kotlin), resources: Self.resources))]
        }
        self.files = files
        self.calls = calls.count
        skipped = sent.count - calls.count
    }

    /// Creates `folder`, which must not exist yet, with every file in it.
    func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for file in files {
            let url = folder.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.data.write(to: url)
        }
    }

    // MARK: - Calls

    private static func query(_ url: URLComponents, masked: URLComponents?) -> [(name: String, value: String?)] {
        func values(_ components: URLComponents?) -> [String: String] {
            Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { "\($0),\($1)" }
        }
        let hidden = values(masked)
        return values(url).sorted { $0.key < $1.key }.map { ($0.key, hidden[$0.key] == $0.value ? $0.value : nil) }
    }

    /// Headers an app can read. The others describe the transfer, or are different every time.
    private static func isWorthKeeping(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["content-type", "location", "link", "retry-after"].contains(name)
            || ["page", "total", "count", "cursor"].contains { name.contains($0) }
    }

    /// Such as `get-users-7.json`.
    private static func fileName(_ info: SnagRequestInfo, path: String) -> String {
        let words = path.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.suffix(4)
        let stem = ([info.requestMethod?.rawValue.lowercased() ?? "get"] + words.map(String.init)).joined(separator: "-").prefix(60)
        let type = info.responseContentType?.lowercased() ?? ""
        let suffix = type.contains("json") ? "json" : type.contains("html") ? "html" : type.contains("xml") ? "xml" : type.hasPrefix("text/") ? "txt" : "bin"
        return "\(stem).\(suffix)"
    }

    // MARK: - Code

    private static func swift(_ call: Call) -> String {
        var parts = ["\"\(call.method)\"", swift(call.path)]
        if !call.query.isEmpty { parts.append("query: [" + call.query.map { "\(swift($0.name)): \($0.value.map(swift) ?? "nil")" }.joined(separator: ", ") + "]") }
        parts.append("status: \(call.status)")
        if !call.headers.isEmpty { parts.append("headers: [" + call.headers.map { "\(swift($0.name)): \(swift($0.value))" }.joined(separator: ", ") + "]") }
        if let file = call.file { parts.append("file: \(swift(file))") }
        return ".init(" + parts.joined(separator: ", ") + "),"
    }

    private static func kotlin(_ call: Call) -> String {
        func map(_ pairs: [(String, String?)]) -> String {
            "mapOf(" + pairs.map { "\(kotlin($0)) to \($1.map(kotlin) ?? "null")" }.joined(separator: ", ") + ")"
        }
        var parts = ["\"\(call.method)\"", kotlin(call.path)]
        if !call.query.isEmpty { parts.append("query = " + map(call.query.map { ($0.name, $0.value) })) }
        parts.append("status = \(call.status)")
        if !call.headers.isEmpty { parts.append("headers = " + map(call.headers.map { ($0.name, $0.value) })) }
        if let file = call.file { parts.append("file = \(kotlin(file))") }
        return "RecordedFlow.Call(" + parts.joined(separator: ", ") + "),"
    }

    private static func swift(_ text: String) -> String { literal(text) { "\\u{\(String($0, radix: 16))}" } }

    private static func kotlin(_ text: String) -> String {
        literal(text) { String(format: "\\u%04x", $0) }.replacing("$", with: "\\$")
    }

    private static func literal(_ text: String, escape: (UInt32) -> String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"", "\\": result += "\\" + String(scalar)
            case _ where scalar.value < 0x20 || scalar.value == 0x7F: result += escape(scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
