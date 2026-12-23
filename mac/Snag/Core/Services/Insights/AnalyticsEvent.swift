import Foundation

/// One event an app reported to an analytics service.
struct AnalyticsEvent: Encodable, Equatable, Identifiable, Sendable {

    struct Property: Encodable, Equatable, Sendable {
        /// Nested names are joined with dots, such as `event_data.product_id`.
        let name: String
        let value: String
        /// Whether it was sent as text, which tells "7" from 7.
        let isText: Bool

        /// The value as JSON.
        var json: String { isText ? JSONValue.quoted(value) : value }
    }

    /// Unique among the events of an app.
    let id: String
    let requestId: String
    let name: String
    let service: String
    let time: Date
    let properties: [Property]
    /// The status of the request that carried it. Nil while the app waits for the response.
    let status: String?
    let failed: Bool
    /// The same event with the same properties came within a second before it.
    var isRepeat = false

    static let repeatWindow: TimeInterval = 1

    /// The events in `calls`, oldest first.
    static func events(in calls: [RunComparison.Call], rules: SecretRules, reveal: Bool = false) -> [AnalyticsEvent] {
        var events = calls.flatMap { AnalyticsReader.events(in: $0, rules: reveal ? nil : rules) }
        events = events.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        var last: [String: Date] = [:]
        for index in events.indices {
            let event = events[index]
            let key = event.service + "\n" + event.name + "\n" + event.properties.map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
            if let earlier = last[key], event.time.timeIntervalSince(earlier) <= repeatWindow { events[index].isRepeat = true }
            last[key] = event.time
        }
        return events
    }
}

/// Finds analytics events in a request body, whichever service it is for.
private enum AnalyticsReader {

    private static let services: [(host: String, name: String)] = [
        ("amplitude.com", "Amplitude"), ("segment.io", "Segment"), ("segment.com", "Segment"), ("mixpanel.com", "Mixpanel"),
        ("posthog.com", "PostHog"), ("rudderstack.com", "RudderStack"), ("rudderlabs.com", "RudderStack"),
        ("google-analytics.com", "Google Analytics"), ("facebook.com", "Meta"), ("braze.com", "Braze"), ("appsflyer", "AppsFlyer"),
    ]
    private static let listNames = ["events", "batch", "data", "custom_events"]
    private static let propertyNames = ["event_properties", "properties", "params", "props", "attributes"]
    private static let addressHints = ["event", "track", "analytic", "ahoy", "collect", "capture", "batch", "telemetry", "activities"]
    private static let maxDepth = 6

    static func events(in call: RunComparison.Call, rules: SecretRules?) -> [AnalyticsEvent] {
        let info = call.info
        guard info.resentFrom == nil, info.requestMethod != .get, info.requestBodyByteCount > 0,
              let url = info.url.flatMap(URLComponents.init(string:)), let host = url.host?.lowercased() else { return [] }
        let service = services.first { host.contains($0.host) }?.name
        let path = url.path.lowercased()
        guard service != nil || addressHints.contains(where: path.contains), let body = json(info) else { return [] }
        return items(in: body).enumerated().compactMap { index, item in
            event(item, id: "\(call.id)-\(index)", call: call, service: service ?? host, rules: rules)
        }
    }

    // MARK: - Body

    private static func json(_ info: SnagRequestInfo) -> JSONValue? {
        guard var data = info.requestBody.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        if let plain = Gzip.decompress(data) { data = plain }
        if let value = JSONValue(data: data) { return value }
        // Older libraries send JSON, plain or in base64, as one field of a form.
        guard let text = String(data: data, encoding: .utf8), text.contains("=") else { return nil }
        var form = URLComponents()
        form.percentEncodedQuery = text.replacing("+", with: "%20").filter { !$0.isWhitespace }
        for name in ["data", "e", "event", "events", "custom_events"] {
            guard let value = form.queryItems?.first(where: { $0.name == name })?.value else { continue }
            if let found = JSONValue(data: Data(value.utf8)) { return found }
            if let decoded = Data(base64Encoded: value), let found = JSONValue(data: decoded) { return found }
        }
        return nil
    }

    private static func items(in body: JSONValue) -> [[String: JSONValue]] {
        switch body {
        case .array(let items):
            return items.compactMap { if case .object(let members) = $0 { members } else { nil } }
        case .object(let members):
            for name in listNames {
                if case .array? = members[name], let list = members[name] { return items(in: list) }
                if case .string(let text)? = members[name], let list = JSONValue(data: Data(text.utf8)), case .array = list { return items(in: list) }
            }
            return [members]
        default: return []
        }
    }

    // MARK: - One event

    private static func event(
        _ item: [String: JSONValue], id: String, call: RunComparison.Call, service: String, rules: SecretRules?
    ) -> AnalyticsEvent? {
        guard let name = name(of: item) else { return nil }
        var properties: [AnalyticsEvent.Property] = []
        if let key = propertyNames.first(where: { if case .object? = item[$0] { true } else { false } }), let value = item[key] {
            flatten(value, name: "", rules: rules, depth: 0, into: &properties)
        } else if item["_eventName"] != nil {
            flatten(.object(item.filter { $0.key != "_eventName" }), name: "", rules: rules, depth: 0, into: &properties)
        }
        let time = ["time", "timestamp", "originalTimestamp", "sentAt", "_logTime"].lazy.compactMap { item[$0].flatMap(date) }.first
        return AnalyticsEvent(
            id: id, requestId: call.id, name: name, service: service,
            time: time ?? call.info.startDate ?? .distantPast, properties: properties,
            status: call.info.isAwaitingResponse ? nil : call.info.failedWithoutResponse ? "ERR" : call.info.statusCode,
            failed: !call.info.isAwaitingResponse && !call.info.succeeded)
    }

    private static func name(of item: [String: JSONValue]) -> String? {
        for key in ["event_type", "event", "_eventName", "event_name", "eventName"] {
            if case .string(let name)? = item[key], !name.isEmpty { return name }
        }
        let hasProperties = propertyNames.contains { if case .object? = item[$0] { true } else { false } }
        if case .string(let name)? = item["name"], !name.isEmpty {
            // Segment names a screen view by its screen.
            if case .string(let type)? = item["type"], ["screen", "page"].contains(type) { return "\(type): \(name)" }
            return hasProperties ? name : nil
        }
        if case .string(let type)? = item["type"], ["identify", "group", "alias", "screen", "page"].contains(type) { return type }
        return nil
    }

    private static func flatten(
        _ value: JSONValue, name: String, rules: SecretRules?, depth: Int, into result: inout [AnalyticsEvent.Property]
    ) {
        if case .object(let members) = value, !members.isEmpty, depth < maxDepth {
            for key in members.keys.sorted() {
                guard let member = members[key] else { continue }
                if let rules, rules.isSecret(key) {
                    result.append(.init(name: name.isEmpty ? key : name + "." + key, value: SecretMasking.dots, isText: true))
                } else {
                    flatten(member, name: name.isEmpty ? key : name + "." + key, rules: rules, depth: depth + 1, into: &result)
                }
            }
            return
        }
        guard !name.isEmpty else { return }
        if case .string(let text) = value {
            result.append(.init(name: name, value: rules.map { SecretMasking.maskURL(text, rules: $0) } ?? text, isText: true))
        } else {
            result.append(.init(name: name, value: rules.map { SecretMasking.maskJSON(value.text, rules: $0) } ?? value.text, isText: false))
        }
    }

    private static func date(_ value: JSONValue) -> Date? {
        switch value {
        case .number(let number):
            let seconds = number.doubleValue
            if (1e9...5e9).contains(seconds) { return Date(timeIntervalSince1970: seconds) }
            return (1e12...5e12).contains(seconds) ? Date(timeIntervalSince1970: seconds / 1_000) : nil
        case .string(let text):
            return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
        default: return nil
        }
    }
}

/// Reads gzip data, which some libraries send as their request body.
enum Gzip {

    /// Nil when `data` is not gzip or is damaged.
    static func decompress(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var index = 10
        if flags & 4 != 0 {
            guard index + 2 <= bytes.count else { return nil }
            index += 2 + Int(bytes[index]) + Int(bytes[index + 1]) << 8
        }
        for flag: UInt8 in [8, 16] where flags & flag != 0 {
            guard index < bytes.count, let end = bytes[index...].firstIndex(of: 0) else { return nil }
            index = end + 1
        }
        if flags & 2 != 0 { index += 2 }
        guard index < bytes.count - 8 else { return nil }
        return try? (Data(bytes[index..<(bytes.count - 8)]) as NSData).decompressed(using: .zlib) as Data
    }
}
