import Foundation

/// The captured traffic a query reads, copied off the main actor.
struct QuerySnapshot: Sendable {

    struct Device: Sendable {
        let id: String
        let name: String
        /// Oldest first.
        let packets: [Packet]
        /// Oldest first.
        let logs: [SnagLog]
    }

    struct Packet: Sendable {
        let id: String
        let receivedAt: Date
        let app: String?
        let bundleId: String?
        let info: SnagRequestInfo
        let curl: String?

        /// When the device started the request, or when Snag received it if the device sent no start time.
        var time: Date { info.startDate ?? receivedAt }
    }

    /// The clock a request's timeout is judged against.
    let takenAt: Date
    let appVersion: String?
    let devices: [Device]
    /// Masks secrets in replies to queries that do not ask to reveal them.
    let secrets: SecretRules
    var connectedApps = 0
    var isCollectingLogs = false
    var allowsResend = false
    /// What a reader of the logs should know, such as that Snag only now began to collect them.
    var logsNote: String?
}

/// Answers a validated query from a snapshot, with no access to app state.
struct QueryEngine: Sendable {

    let snapshot: QuerySnapshot

    func reply(to request: QueryRequest) throws(QueryError) -> Data {
        switch request.command {
        case .status:
            return Self.encode(StatusResult(
                appVersion: snapshot.appVersion,
                devices: snapshot.devices.count,
                requests: snapshot.devices.reduce(0) { $0 + $1.packets.count },
                connectedApps: snapshot.connectedApps,
                collectingLogs: snapshot.isCollectingLogs,
                resendAllowed: snapshot.allowsResend))
        case .devices:
            return Self.encode(devices(matching: request).map(DeviceRow.init))
        case .requests:
            return Self.encode(requests(matching: request))
        case .request:
            return Self.encode(try detail(for: request))
        case .logs:
            return Self.encode(logs(matching: request), note: snapshot.logsNote)
        case .compare:
            return Self.encode(try comparison(for: request))
        case .wait:
            throw .badRequest("“wait” is answered as requests arrive, not from a snapshot.")
        }
    }

    static func errorReply(_ error: QueryError) -> Data {
        let body: [String: Any] = ["ok": false, "error": ["code": error.code, "message": error.localizedDescription]]
        do {
            return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        } catch {
            preconditionFailure("A fixed error reply failed to encode: \(error)")
        }
    }

    // MARK: - Devices

    private func devices(matching request: QueryRequest) -> [QuerySnapshot.Device] {
        snapshot.devices.filter { device in
            if let wanted = request.device,
               device.id.caseInsensitiveCompare(wanted) != .orderedSame, device.name != wanted {
                return false
            }
            if request.command == .devices, let bundle = request.bundle,
               !device.packets.contains(where: { $0.bundleId == bundle }) {
                return false
            }
            return true
        }
    }

    // MARK: - Requests

    private func requests(matching request: QueryRequest) -> [RequestRow] {
        let matches = devices(matching: request).flatMap { device in
            device.packets
                .filter { self.matches($0, request) }
                .map { (packet: $0, device: device) }
        }
        let limit = request.limit ?? QueryRequest.defaultRequestLimit
        return Self.newest(matches, limit: limit, time: \.packet.time)
            .map { RequestRow(packet: $0.packet, device: $0.device, now: snapshot.takenAt, secrets: secrets(for: request)) }
    }

    // MARK: - Waiting

    func finishedIds() -> Set<String> {
        Set(snapshot.devices.flatMap(\.packets).filter { !$0.info.isAwaitingResponse }.map(\.id))
    }

    /// The newest match that has its response. `since` counts from when Snag first saw a request,
    /// because the device's clock can differ from the clock of whoever is waiting.
    func finished(matching request: QueryRequest, except seen: Set<String>) -> String? {
        waited(matching: request) { !$0.info.isAwaitingResponse && !seen.contains($0.id) }
            .max { $0.receivedAt < $1.receivedAt }?.id
    }

    func pending(matching request: QueryRequest) -> [String] {
        var request = request
        request.status = []
        return waited(matching: request) { Self.state(of: $0, at: snapshot.takenAt) == "pending" }.map(\.id)
    }

    private func waited(
        matching request: QueryRequest, where isWanted: (QuerySnapshot.Packet) -> Bool
    ) -> [QuerySnapshot.Packet] {
        var filter = request
        filter.since = nil
        // A resent request says nothing about what the app does.
        return devices(matching: request).flatMap(\.packets).filter { packet in
            packet.info.resentFrom == nil && isWanted(packet) && request.since.map { packet.receivedAt >= $0 } ?? true && matches(packet, filter)
        }
    }

    /// The last `limit` items by time, oldest first, keeping arrival order for equal times.
    private static func newest<Item>(_ items: [Item], limit: Int, time: (Item) -> Date) -> [Item] {
        let ordered = items.enumerated().sorted { lhs, rhs in
            let left = time(lhs.element), right = time(rhs.element)
            return left == right ? lhs.offset < rhs.offset : left < right
        }
        return ordered.suffix(limit).map(\.element)
    }

    private func secrets(for request: QueryRequest) -> SecretRules? {
        request.reveal ? nil : snapshot.secrets
    }

    private func matches(_ packet: QuerySnapshot.Packet, _ request: QueryRequest) -> Bool {
        let info = packet.info
        if let since = request.since, packet.time < since { return false }
        if let bundle = request.bundle, packet.bundleId != bundle { return false }
        if let method = request.method, info.requestMethod?.rawValue != method { return false }
        if let kind = request.kind, RequestKind(contentType: info.responseContentType, url: info.url) != kind { return false }
        if let url = request.url, !(info.url ?? "").localizedCaseInsensitiveContains(url) { return false }
        if !request.status.isEmpty,
           !request.status.contains(where: { Self.status(of: packet, at: snapshot.takenAt, matches: $0) }) {
            return false
        }
        if let search = request.search, !RequestSearch.matches(info, RequestSearchTerm(text: search, scope: .everywhere)) {
            return false
        }
        return true
    }

    /// `pending` or `timeout` while the response is outstanding, else nil.
    static func state(of packet: QuerySnapshot.Packet, at now: Date) -> String? {
        guard packet.info.isAwaitingResponse else { return nil }
        return packet.info.hasTimedOut(startedAt: packet.time, now: now) ? "timeout" : "pending"
    }

    private static func status(
        of packet: QuerySnapshot.Packet, at now: Date, matches filter: QueryRequest.StatusFilter
    ) -> Bool {
        let code = packet.info.statusCode
        switch filter {
        case .pending: return state(of: packet, at: now) == "pending"
        case .timeout: return state(of: packet, at: now) == "timeout"
        case .exact(let wanted): return code == wanted
        case .classOf(let digit): return code?.count == 3 && code?.first == digit
        }
    }

    // MARK: - One request

    private func detail(for request: QueryRequest) throws(QueryError) -> RequestDetail {
        guard let id = request.id else { throw .badRequest("“request” needs the request’s “id”.") }
        let (packet, device) = try captured(id: id)
        return RequestDetail(
            packet: packet, device: device, maxBodyBytes: request.maxBodyBytes ?? QueryRequest.defaultMaxBodyBytes,
            now: snapshot.takenAt, slowdown: slowdown(of: packet, on: device), secrets: secrets(for: request))
    }

    private func slowdown(of packet: QuerySnapshot.Packet, on device: QuerySnapshot.Device) -> Slowdown? {
        let sameApp = device.packets.filter { $0.bundleId == packet.bundleId }
        guard let index = sameApp.lastIndex(where: { $0.id == packet.id }),
              let earlier = EndpointHistory.calls(like: packet.info, in: sameApp[..<index], info: \.info) else { return nil }
        return Slowdown(of: packet.info, earlier: earlier.map(\.info))
    }

    private func captured(id: String) throws(QueryError) -> (QuerySnapshot.Packet, QuerySnapshot.Device) {
        for device in snapshot.devices {
            if let packet = device.packets.last(where: { $0.id == id }) { return (packet, device) }
        }
        throw .notFound("No captured request has id “\(id)”. Snag keeps \(RequestLimit.summary).")
    }

    // MARK: - Two requests

    private func comparison(for request: QueryRequest) throws(QueryError) -> ComparisonResult {
        guard let id = request.id, let other = request.other else {
            throw .badRequest("“compare” needs two request ids, “id” and “other”.")
        }
        let (a, deviceA) = try captured(id: id)
        let (b, deviceB) = try captured(id: other)
        let secrets = secrets(for: request)
        let comparison = RequestComparison(
            a: a.info, b: b.info, rules: secrets, limit: request.limit ?? QueryRequest.defaultCompareLimit)
        return ComparisonResult(
            a: RequestRow(packet: a, device: deviceA, now: snapshot.takenAt, secrets: secrets),
            b: RequestRow(packet: b, device: deviceB, now: snapshot.takenAt, secrets: secrets),
            identical: comparison.isIdentical,
            sections: comparison.sections,
            timing: TimingComparison(a: a.info, b: b.info))
    }

    // MARK: - Logs

    private func logs(matching request: QueryRequest) -> [LogRow] {
        let matches = devices(matching: request).flatMap { device in
            device.logs.lazy.filter { log in
                if let since = request.since, log.timestamp < since { return false }
                if let level = request.level, log.level.caseInsensitiveCompare(level) != .orderedSame { return false }
                if let search = request.search,
                   !log.message.localizedCaseInsensitiveContains(search),
                   !(log.tag ?? "").localizedCaseInsensitiveContains(search) {
                    return false
                }
                return true
            }.map { (log: $0, device: device) }
        }
        let limit = request.limit ?? QueryRequest.defaultLogLimit
        return Self.newest(matches, limit: limit, time: \.log.timestamp)
            .map { LogRow(log: $0.log, device: $0.device, secrets: secrets(for: request)) }
    }

    // MARK: - Encoding

    private struct Reply<Result: Encodable>: Encodable {
        let ok = true
        let result: Result
        let note: String?
    }

    static func encode<Result: Encodable>(_ result: Result, note: String? = nil) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(timestampStyle))
        }
        do {
            return try encoder.encode(Reply(result: result, note: note))
        } catch {
            preconditionFailure("Query results hold only strings and numbers, yet encoding failed: \(error)")
        }
    }
}

// MARK: - Results

private let timestampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

private struct StatusResult: Encodable {
    let appVersion: String?
    let devices: Int
    let requests: Int
    let connectedApps: Int
    let collectingLogs: Bool
    let resendAllowed: Bool
}

private struct DeviceRow: Encodable {
    let id: String
    let name: String
    let apps: [App]
    let requests: Int
    let logs: Int

    struct App: Encodable {
        let bundleId: String
        let name: String?
        let requests: Int
    }

    init(_ device: QuerySnapshot.Device) {
        id = device.id
        name = device.name
        var counts: [String: (name: String?, requests: Int)] = [:]
        for packet in device.packets {
            guard let bundleId = packet.bundleId else { continue }
            counts[bundleId, default: (packet.app, 0)].requests += 1
        }
        apps = counts.keys.sorted().compactMap { key in
            counts[key].map { App(bundleId: key, name: $0.name, requests: $0.requests) }
        }
        requests = device.packets.count
        logs = device.logs.count
    }
}

private struct RequestRow: Encodable {
    let id: String
    let time: String
    let receivedAt: String
    let method: String?
    let url: String?
    let status: String
    let durationMs: Int?
    let requestBytes: Int
    let responseBytes: Int
    let responseType: String?
    /// The mock rule that answered the request, when one did.
    let mockId: String?
    /// What a test condition did to the request: delayed, failed, replayed or not_recorded.
    let simulated: String?
    /// The captured request this one repeats. Snag sent it, not the app.
    let resentFrom: String?
    /// Why the request failed.
    let error: String?
    /// The app's function that sent the request.
    let sentBy: String?
    let app: String?
    let bundleId: String?
    let device: String
    let deviceId: String
    let link: String
    /// What the server logs the request under.
    let serverRequestId: String?

    /// `secrets` nil shows the URL as captured.
    init(packet: QuerySnapshot.Packet, device: QuerySnapshot.Device, now: Date, secrets: SecretRules?) {
        let info = packet.info
        id = packet.id
        link = RequestLink.url(for: packet.id).absoluteString
        serverRequestId = ServerLog.requestId(of: info, rules: secrets)
        time = packet.time.formatted(timestampStyle)
        receivedAt = packet.receivedAt.formatted(timestampStyle)
        method = info.requestMethod?.rawValue
        url = secrets.flatMap { rules in info.url.map { SecretMasking.maskURL($0, rules: rules) } } ?? info.url
        status = QueryEngine.state(of: packet, at: now) ?? (info.statusCode ?? "")
        if let start = info.startDate, let end = info.endDate {
            durationMs = Int((end.timeIntervalSince(start) * 1_000).rounded())
        } else {
            durationMs = nil
        }
        requestBytes = info.requestBodyByteCount
        responseBytes = info.responseDataByteCount
        responseType = info.responseContentType
        mockId = info.mockId
        simulated = info.simulated
        resentFrom = info.resentFrom
        error = secrets.flatMap { rules in info.error.map { SecretMasking.maskText($0, rules: rules) } } ?? info.error
        sentBy = CallSite.main(info.caller)?.title
        app = packet.app
        bundleId = packet.bundleId
        self.device = device.name
        deviceId = device.id
    }
}

private struct ComparisonResult: Encodable {
    let a: RequestRow
    let b: RequestRow
    let identical: Bool
    let sections: [RequestComparison.Section]
    /// Where the time of each went. It does not count as a difference.
    let timing: TimingComparison?
}

private struct TimingRow: Encodable {
    let url: String?
    let reusedConnection: Bool?
    let fromCache: Bool?
    let phases: [Phase]

    struct Phase: Encodable {
        let name: String
        /// Since the request started.
        let startMs: Double
        let durationMs: Double
    }

    init(_ timing: RequestTiming, start: Date) {
        func rounded(_ milliseconds: Double) -> Double { (milliseconds * 10).rounded() / 10 }
        url = timing.url
        reusedConnection = timing.reusedConnection
        fromCache = timing.fromCache
        phases = timing.phases.map {
            Phase(name: $0.name, startMs: rounded($0.start.timeIntervalSince(start) * 1_000), durationMs: rounded($0.milliseconds))
        }
    }
}

private struct SlowdownRow: Encodable {
    let times: Double
    let usualMs: Double
    let cause: TimeSpent.Part?
    let text: String

    init(_ slowdown: Slowdown) {
        times = (slowdown.times * 10).rounded() / 10
        usualMs = (slowdown.usualMs * 10).rounded() / 10
        cause = slowdown.cause?.part
        text = slowdown.text
    }
}

private struct RequestDetail: Encodable {
    let summary: RequestRow
    /// The app's functions that led to the request, innermost first.
    let callers: [CallSite]
    /// Where the time went, one entry per request sent. Nil when the device did not measure it.
    let timing: [TimingRow]?
    /// Set when the endpoint is usually at least twice as fast.
    let slowdown: SlowdownRow?
    let requestHeaders: [String: String]
    let responseHeaders: [String: String]
    let requestBody: QueryBody?
    let responseBody: QueryBody?
    let curl: String?

    /// `secrets` nil shows the request as captured.
    init(
        packet: QuerySnapshot.Packet, device: QuerySnapshot.Device, maxBodyBytes: Int, now: Date,
        slowdown: Slowdown?, secrets: SecretRules?
    ) {
        self.slowdown = slowdown.map(SlowdownRow.init)
        summary = RequestRow(packet: packet, device: device, now: now, secrets: secrets)
        callers = CallSite.all(packet.info.caller)
        let info = secrets.map(packet.info.masked) ?? packet.info
        timing = info.timing?.map { TimingRow($0, start: packet.time) }
        requestHeaders = info.requestHeaders ?? [:]
        responseHeaders = info.responseHeaders ?? [:]
        requestBody = info.requestBody.map { QueryBody(base64: $0, limit: maxBodyBytes) }
        responseBody = info.responseData.map { QueryBody(base64: $0, limit: maxBodyBytes) }
        curl = packet.curl
    }
}

/// A body as text when it is UTF-8, else as base64, cut to the caller's byte limit.
struct QueryBody: Encodable, Equatable {
    let encoding: String
    let content: String?
    let byteCount: Int
    let truncated: Bool
    let error: String?

    init(base64: String, limit: Int) {
        guard let data = Data(base64Encoded: base64) else {
            encoding = "none"
            content = nil
            byteCount = 0
            truncated = false
            error = "The device sent a body that is not valid base64."
            return
        }
        byteCount = data.count
        truncated = data.count > limit
        error = nil
        let kept = data.prefix(limit)
        if let text = Self.utf8(kept, cut: truncated) {
            encoding = "utf8"
            content = text
        } else {
            encoding = "base64"
            content = kept.base64EncodedString()
        }
    }

    /// Decodes UTF-8, dropping up to three trailing bytes of a character split by the cut.
    private static func utf8(_ data: Data, cut: Bool) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        guard cut else { return nil }
        for drop in 1...3 where data.count > drop {
            if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
        }
        return nil
    }
}

private struct LogRow: Encodable {
    let time: String
    let level: String
    let tag: String?
    let message: String
    let device: String
    let deviceId: String

    /// `secrets` nil shows the message as captured.
    init(log: SnagLog, device: QuerySnapshot.Device, secrets: SecretRules?) {
        time = log.timestamp.formatted(timestampStyle)
        level = log.level
        tag = log.tag
        message = secrets.map { SecretMasking.maskText(log.message, rules: $0) } ?? log.message
        self.device = device.name
        deviceId = device.id
    }
}
