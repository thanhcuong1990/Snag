import Foundation

/// What is worth fixing in one app's requests: failures, waste and requests that are not safe.
struct TrafficCheck: Encodable, Equatable, Sendable {

    enum Kind: String, Encodable, CaseIterable, Sendable {
        case failing, insecure
        case secretInURL = "secret_in_url"
        case duplicate, frequent
        case oneByOne = "one_by_one"
        case unchanged, sequential, slow, large
    }

    struct Finding: Encodable, Equatable, Sendable {
        let kind: Kind
        /// Nil when the finding is about several endpoints.
        let endpoint: RunComparison.Endpoint?
        /// How many requests it is about. `ids` holds the first ones.
        let count: Int
        let ids: [String]
        /// Failures: the requests to the endpoint, failed or not.
        var total: Int?
        var milliseconds: Int?
        var bytes: Int?
        /// Statuses of failures, or names of URL parameters.
        var values: [String]?
        /// The endpoints of sequential requests, in order.
        var path: [RunComparison.Endpoint]?
    }

    typealias Call = RunComparison.Call

    let findings: [Finding]
    let requests: Int

    static let maxIds = 20
    /// Stands for a status when no response arrived.
    static let noResponse = "ERR"
    static let duplicateWindow: TimeInterval = 1
    static let minimumFrequent = 20
    static let minimumOneByOne = 5
    static let minimumUnchanged = 3
    static let minimumUnchangedBytes = 1_024
    static let minimumSequential = 3
    static let sequentialGap: TimeInterval = 0.05
    static let slowSeconds: TimeInterval = 1
    static let largeResponseBytes = 500_000
    static let largeMediaBytes = 1_000_000

    init(_ calls: [Call], rules: SecretRules) {
        requests = calls.count
        // Snag answered or changed these, so they say nothing about the server.
        let real = calls.filter { !$0.info.isSimulated }
        let api = real.filter { RunFilter().includes($0.info) }
        let endpoints = RunComparison.byEndpoint(api)

        var found: [Finding] = []
        for group in endpoints {
            let (endpoint, calls) = (group.endpoint, group.calls)
            found += [
                Self.failing(endpoint, calls), Self.duplicate(endpoint, calls), Self.oneByOne(endpoint, calls),
                Self.frequent(endpoint, calls), Self.unchanged(endpoint, calls), Self.slow(endpoint, calls),
                Self.large(endpoint, calls, over: Self.largeResponseBytes),
            ].compactMap { $0 }
        }
        let media = real.filter { RequestKind(contentType: $0.info.responseContentType, url: $0.info.url) == .media }
        found += RunComparison.byEndpoint(media).compactMap { Self.large($0.endpoint, $0.calls, over: Self.largeMediaBytes) }
        for group in RunComparison.byEndpoint(real) {
            found += [Self.insecure(group.endpoint, group.calls), Self.secretInURL(group.endpoint, group.calls, rules: rules)].compactMap { $0 }
        }
        found += Self.sequential(api)

        let order = Dictionary(uniqueKeysWithValues: Kind.allCases.enumerated().map { ($1, $0) })
        findings = found.enumerated().sorted {
            (order[$0.element.kind] ?? 0, -$0.element.count, $0.offset) < (order[$1.element.kind] ?? 0, -$1.element.count, $1.offset)
        }.map(\.element)
    }

    // MARK: - Checks on one endpoint

    private static func failing(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        let failed = calls.filter { call in
            !call.info.isAwaitingResponse && !call.info.succeeded && !wasCancelled(call.info)
        }
        guard !failed.isEmpty else { return nil }
        let statuses = Set(failed.map { call in
            // The SDKs send "---" when a request ended without a status.
            guard !call.info.failedWithoutResponse, let code = call.info.statusCode, Int(code) != nil else { return Self.noResponse }
            return code
        }).sorted()
        return finding(.failing, endpoint, failed) {
            $0.total = calls.count
            $0.values = statuses
        }
    }

    /// The app gave up on the request itself, for example because its screen closed.
    private static func wasCancelled(_ info: SnagRequestInfo) -> Bool {
        guard let error = info.error else { return false }
        return error.contains("-999") || error.hasSuffix("IOException: Canceled")
    }

    /// The same request sent again before the app can have needed it again.
    private static func duplicate(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        var last: [String: Date] = [:]
        var again: [Call] = []
        for call in calls {
            guard let start = call.info.startDate, let url = call.info.url else { continue }
            let key = url + "\n" + (call.info.requestBody ?? "")
            if let previous = last[key], start.timeIntervalSince(previous) <= duplicateWindow { again.append(call) }
            last[key] = start
        }
        return again.isEmpty ? nil : finding(.duplicate, endpoint, again)
    }

    /// Many different items of one kind requested at once, each on its own.
    private static func oneByOne(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        guard endpoint.path.contains("{id}") else { return nil }
        let timed = calls.compactMap { call in call.info.startDate.map { (call: call, start: $0) } }
        var best: ArraySlice<(call: Call, start: Date)> = []
        var first = 0
        for index in timed.indices {
            while timed[index].start.timeIntervalSince(timed[first].start) > duplicateWindow { first += 1 }
            if index - first + 1 > best.count { best = timed[first...index] }
        }
        guard Set(best.map(\.call.info.url)).count >= minimumOneByOne else { return nil }
        return finding(.oneByOne, endpoint, best.map(\.call))
    }

    private static func frequent(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        guard calls.count >= minimumFrequent else { return nil }
        let starts = calls.compactMap(\.info.startDate)
        let gaps = zip(starts.dropFirst(), starts).map { $0.timeIntervalSince($1) }
        return finding(.frequent, endpoint, calls) { $0.milliseconds = median(gaps).map { Int($0 * 1_000) } }
    }

    /// A response downloaded again although the server's answer had not changed.
    private static func unchanged(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        let complete = calls.filter {
            $0.info.requestMethod == .get && $0.info.statusCode == "200" && !$0.info.isResponseBodyIncomplete
                && $0.info.responseDataByteCount >= minimumUnchangedBytes
        }
        let repeats = Dictionary(grouping: complete) { $0.info.url }.values.compactMap { same -> [Call]? in
            // Reading a body unpacks it, so only those with enough others of the same size are compared.
            Dictionary(grouping: same) { $0.info.responseDataByteCount }.values.filter { $0.count >= minimumUnchanged }
                .compactMap { sameSize in Dictionary(grouping: sameSize) { $0.info.responseData }.values.max { $0.count < $1.count } }
                .filter { $0.count >= minimumUnchanged }.max { $0.count < $1.count }
        }
        guard let most = repeats.max(by: { $0.count < $1.count }) else { return nil }
        return finding(.unchanged, endpoint, most) {
            $0.bytes = most.dropFirst().reduce(0) { $0 + $1.info.responseDataByteCount }
        }
    }

    private static func slow(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        let answered = calls.filter(\.info.succeeded)
        guard let usual = median(answered.compactMap(\.info.duration)), usual >= slowSeconds else { return nil }
        return finding(.slow, endpoint, answered) { $0.milliseconds = Int(usual * 1_000) }
    }

    private static func large(_ endpoint: RunComparison.Endpoint, _ calls: [Call], over limit: Int) -> Finding? {
        func size(_ call: Call) -> Int {
            max(call.info.responseDataByteCount, call.info.responseHeader("content-length").flatMap { Int($0) } ?? 0)
        }
        let big = calls.filter { size($0) >= limit }.sorted { size($0) > size($1) }
        guard let biggest = big.first else { return nil }
        return finding(.large, endpoint, big) { $0.bytes = size(biggest) }
    }

    private static func insecure(_ endpoint: RunComparison.Endpoint, _ calls: [Call]) -> Finding? {
        let plain = calls.filter { call in
            guard let url = call.info.url.flatMap(URLComponents.init(string:)), url.scheme?.lowercased() == "http" else { return false }
            return !isLocal(url.host ?? "")
        }
        return plain.isEmpty ? nil : finding(.insecure, endpoint, plain)
    }

    /// A server on the developer's own machine or network.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.contains(":")
            || host.firstMatch(of: /^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/) != nil
    }

    private static func secretInURL(_ endpoint: RunComparison.Endpoint, _ calls: [Call], rules: SecretRules) -> Finding? {
        var names = Set<String>()
        let leaking = calls.filter { call in
            let query = call.info.url.flatMap(URLComponents.init(string:))?.queryItems ?? []
            let secret = query.filter {
                !($0.value ?? "").isEmpty && rules.isSecret($0.name) && SecretRules.normalize($0.name) != "deviceid"
            }
            names.formUnion(secret.map(\.name))
            return !secret.isEmpty
        }
        return leaking.isEmpty ? nil : finding(.secretInURL, endpoint, leaking) { $0.values = names.sorted() }
    }

    // MARK: - Checks across endpoints

    /// Requests that each waited for the one before, while nothing else was running.
    private static func sequential(_ calls: [Call]) -> [Finding] {
        let timed = calls.compactMap { call -> (call: Call, start: Date, end: Date)? in
            guard let start = call.info.startDate, let end = call.info.endDate else { return nil }
            return (call, start, end)
        }.sorted { $0.start < $1.start }
        var chains: [[(call: Call, start: Date, end: Date)]] = []
        var chain: [(call: Call, start: Date, end: Date)] = []
        var busyUntil = Date.distantPast
        for item in timed {
            let gap = item.start.timeIntervalSince(busyUntil)
            if let last = chain.last, last.end == busyUntil, gap >= 0, gap <= sequentialGap {
                chain.append(item)
            } else {
                if gap < 0, !chain.isEmpty { chain.removeLast() }
                chains.append(chain)
                chain = gap < 0 ? [] : [item]
            }
            busyUntil = max(busyUntil, item.end)
        }
        chains.append(chain)

        var seen = Set<[RunComparison.Endpoint]>()
        return chains.compactMap { chain in
            let path = chain.map { RunComparison.Endpoint($0.call.info) }
            guard Set(path).count >= minimumSequential, let first = chain.first, let last = chain.last,
                  seen.insert(path).inserted else { return nil }
            var result = Finding(kind: .sequential, endpoint: nil, count: chain.count, ids: chain.prefix(maxIds).map(\.call.id))
            result.milliseconds = Int(last.end.timeIntervalSince(first.start) * 1_000)
            result.path = Array(path.prefix(maxIds))
            return result
        }
    }

    // MARK: - Helpers

    private static func finding(
        _ kind: Kind, _ endpoint: RunComparison.Endpoint, _ calls: [Call], _ fill: (inout Finding) -> Void = { _ in }
    ) -> Finding {
        var result = Finding(kind: kind, endpoint: endpoint, count: calls.count, ids: calls.prefix(maxIds).map(\.id))
        fill(&result)
        return result
    }

    private static func median(_ values: [TimeInterval]) -> TimeInterval? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }
}
