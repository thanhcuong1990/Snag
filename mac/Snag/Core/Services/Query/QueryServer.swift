import Darwin
import Foundation
import os

/// Serves queries on a `0600` Unix socket: one JSON line in, one JSON reply out.
@MainActor
final class QueryServer {

    static let shared = QueryServer()

    nonisolated static var socketURL: URL {
        CaptureControl.supportDirectory.appendingPathComponent("query.sock")
    }

    /// Leaves room for a mock body with every byte escaped.
    nonisolated private static let maxQueryBytes = 6 * MockRule.maxBodyBytes
    nonisolated private static let readTimeoutSeconds = 5
    nonisolated private static let logger = Logger(subsystem: "com.snag", category: "query")

    private var source: DispatchSourceRead?
    private var socketInode: ino_t?
    private let connectionQueue = DispatchQueue(label: "com.snag.query", attributes: .concurrent)

    private init() {}

    /// Ignores SIGPIPE for the process, so a client that hangs up fails one write instead of ending Snag.
    func start() {
        guard source == nil else { return }
        signal(SIGPIPE, SIG_IGN)
        do {
            let fd = try Self.listen(at: Self.socketURL)
            socketInode = try Self.inode(of: Self.socketURL)
            source = Self.acceptSource(for: fd, on: connectionQueue)
        } catch {
            Self.logger.error("Query socket unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Closes the socket and removes its file unless a newer Snag has replaced it.
    func stop() {
        source?.cancel()
        source = nil
        let url = Self.socketURL
        if let socketInode, (try? Self.inode(of: url)) == socketInode {
            unlink(url.path)
        }
        socketInode = nil
    }

    nonisolated private static func acceptSource(for fd: Int32, on queue: DispatchQueue) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            queue.async { serve(client) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    // MARK: - Socket setup

    private struct SocketError: LocalizedError {
        let errorDescription: String?
        init(_ step: String, errno code: Int32 = errno) {
            errorDescription = "\(step) failed: \(String(cString: strerror(code)))"
        }
        init(message: String) { errorDescription = message }
    }

    /// Binds under a private name, sets mode `0600`, then renames the socket into place.
    nonisolated private static func listen(at url: URL) throws -> Int32 {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if isServing(url) {
            throw SocketError(message: "Another Snag is already serving queries at \(url.path).")
        }
        let staging = url.deletingLastPathComponent()
            .appendingPathComponent("query-\(getpid()).sock")
        unlink(staging.path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError("socket") }
        do {
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let path = Array(staging.path.utf8CString)
            let capacity = MemoryLayout.size(ofValue: address.sun_path)
            guard path.count <= capacity else {
                throw SocketError(message: "The socket path is longer than \(capacity - 1) bytes: \(url.path)")
            }
            withUnsafeMutableBytes(of: &address.sun_path) { raw in
                path.withUnsafeBytes { raw.copyMemory(from: $0) }
            }
            let length = socklen_t(MemoryLayout<sockaddr_un>.size)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
            }
            guard bound == 0 else { throw SocketError("bind") }
            guard chmod(staging.path, 0o600) == 0 else { throw SocketError("chmod") }
            guard rename(staging.path, url.path) == 0 else { throw SocketError("rename") }
            guard Darwin.listen(fd, 16) == 0 else { throw SocketError("listen") }
            return fd
        } catch {
            close(fd)
            unlink(staging.path)
            throw error
        }
    }

    nonisolated private static func isServing(_ url: URL) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            path.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
        } == 0
    }

    nonisolated private static func inode(of url: URL) throws -> ino_t {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw SocketError("lstat") }
        return info.st_ino
    }

    // MARK: - One connection

    nonisolated private static func serve(_ client: Int32) {
        defer { close(client) }
        var timeout = timeval(tv_sec: readTimeoutSeconds, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let reply: Data
        do {
            reply = try answer(readLine(client))
        } catch {
            reply = QueryEngine.errorReply(error)
        }
        write(reply + Data("\n".utf8), to: client)
    }

    nonisolated private static func answer(_ line: Data) throws(QueryError) -> Data {
        if let mockQuery = try MockQuery.parse(line) {
            return QueryEngine.encode(try onMain { () throws(QueryError) in try MockQueryRunner.live().run(mockQuery) })
        }
        if let resend = try ResendQuery.parse(line) {
            return try answer(resend)
        }
        if let runs = try RunQuery.parse(line, now: Date()) {
            var request = QueryRequest(command: .requests)
            request.reveal = runs.reveal
            let snapshot = try onMain { () throws(QueryError) in QuerySnapshotBuilder.capture(for: request) }
            return try QueryEngine(snapshot: snapshot).reply(to: runs)
        }
        if let insight = try InsightQuery.parse(line, now: Date()) {
            if insight.command == .apiChanges {
                return QueryEngine.encode(try onMain { () throws(QueryError) in try insight.changes(from: .shared) })
            }
            var request = QueryRequest(command: .requests)
            request.reveal = insight.reveal
            let snapshot = try onMain { () throws(QueryError) in QuerySnapshotBuilder.capture(for: request) }
            let changes = insight.command != .flowCheck ? nil : try onMain { () throws(QueryError) in
                APIChangeWatcher.shared.isOn ? insight.matching(APIChangeWatcher.shared.changes) : nil
            }
            return try QueryEngine(snapshot: snapshot).reply(to: insight, changes: changes)
        }
        if let breaking = try BreakQuery.parse(line) {
            return QueryEngine.encode(try answer(breaking))
        }
        if let story = try StoryQuery.parse(line) {
            let outcome = try onMain { () throws(QueryError) in try story.perform(with: .shared) }
            return QueryEngine.encode(outcome.report(withFiles: story == .save))
        }
        if let simulation = try SimulationQuery.parse(line, now: Date()) {
            return QueryEngine.encode(try answer(simulation))
        }
        let request = try QueryRequest.parse(line, now: Date())
        if request.command == .wait { return try wait(for: request) }
        let snapshot = try onMain { () throws(QueryError) in QuerySnapshotBuilder.capture(for: request) }
        return try QueryEngine(snapshot: snapshot).reply(to: request)
    }

    nonisolated private static func answer(_ query: BreakQuery) throws(QueryError) -> BreakReport {
        guard case .start(let start) = query else {
            return try onMain { () throws(QueryError) in try BreakQueryRunner.live().perform(query) }
        }
        let source = try onMain { () throws(QueryError) in try BreakQueryRunner.live().source(start.id) }
        let cases = BreakCase.cases(for: source.value, changes: start.changes, field: start.field)
        return try onMain { () throws(QueryError) in try BreakQueryRunner.live().start(start, source, cases: cases) }
    }

    nonisolated private static func answer(_ query: SimulationQuery) throws(QueryError) -> SimulationResult {
        switch query {
        case .list:
            return try onMain { () throws(QueryError) in SimulationQueryRunner.live().result() }
        case .badDay(let app, let badDay):
            return try onMain { () throws(QueryError) in try SimulationQueryRunner.live().set(badDay, for: app) }
        case .remove(let id):
            return try onMain { () throws(QueryError) in try SimulationQueryRunner.live().remove(id) }
        case .replay(let app, let id, let asksServer):
            let (target, info) = try onMain { () throws(QueryError) in
                let runner = SimulationQueryRunner.live()
                return (try runner.target(app, turningOn: id != nil), try id.map { id throws(QueryError) in try runner.session(id) })
            }
            var session: SavedSession?
            if let info {
                do {
                    session = SavedSession(info: info, entries: try SessionFiles.standard.entries(of: info.id))
                } catch {
                    throw .badRequest("Snag could not read the session. \(error.localizedDescription)")
                }
            }
            return try onMain { [session] () throws(QueryError) in
                SimulationStore.shared.setReplay(session.map { .init(session: $0, asksServer: asksServer) }, for: target)
                return SimulationQueryRunner.live().result()
            }
        case .save(let name, let side, let url):
            let snapshot = try onMain { () throws(QueryError) in QuerySnapshotBuilder.capture(for: QueryRequest(command: .requests)) }
            let run = try QueryEngine(snapshot: snapshot).run("", side, filter: RunFilter(url: url, apiOnly: false))
            let info: SavedSession.Info
            do {
                let app = run.summary.app, bundleId = run.summary.bundleId
                let session = try SavedSession(
                    name: name ?? SimulationController.name(app: app ?? bundleId), app: app, bundleId: bundleId, calls: run.calls)
                try SessionFiles.standard.write(session)
                info = session.info
            } catch {
                throw .badRequest(error.localizedDescription)
            }
            return try onMain { () throws(QueryError) in
                SimulationStore.shared.add(info)
                return SimulationQueryRunner.live().result(saved: info)
            }
        }
    }

    nonisolated private static func answer(_ resend: ResendQuery) throws(QueryError) -> Data {
        let finished = DispatchSemaphore(value: 0)
        let id = try onMain { () throws(QueryError) in
            try RequestResender.start(resend) { finished.signal() }
        }
        // A request still running by then is returned as pending.
        _ = finished.wait(timeout: .now() + RequestResender.timeout + 1)
        return try detail(id: id, maxBodyBytes: resend.maxBodyBytes, reveal: resend.reveal)
    }

    nonisolated private static func wait(for request: QueryRequest) throws(QueryError) -> Data {
        let seconds = request.timeoutSeconds ?? QueryRequest.defaultWaitSeconds
        let deadline = DispatchTime.now() + .seconds(seconds)
        let changed = DispatchSemaphore(value: 0)
        let waiter = try onMain { () throws(QueryError) in RequestWaiter(for: request, changed: changed) }
        defer { DispatchQueue.main.async { waiter.stop() } }
        while true {
            if let id = try onMain({ () throws(QueryError) in waiter.match() }) {
                return try detail(id: id, maxBodyBytes: request.maxBodyBytes, reveal: request.reveal)
            }
            guard changed.wait(timeout: deadline) == .success else {
                throw try onMain { () throws(QueryError) in waiter.timeoutError(seconds: seconds) }
            }
            // One look covers every request of a burst.
            Thread.sleep(forTimeInterval: 0.05)
            while changed.wait(timeout: .now()) == .success {}
        }
    }

    nonisolated private static func detail(id: String, maxBodyBytes: Int?, reveal: Bool) throws(QueryError) -> Data {
        var request = QueryRequest(command: .request)
        request.id = id
        request.maxBodyBytes = maxBodyBytes
        request.reveal = reveal
        let snapshot = try onMain { () throws(QueryError) in QuerySnapshotBuilder.capture(for: request) }
        return try QueryEngine(snapshot: snapshot).reply(to: request)
    }

    nonisolated private static func onMain<Value: Sendable>(
        _ body: @MainActor () throws(QueryError) -> Value
    ) throws(QueryError) -> Value {
        let result = DispatchQueue.main.sync {
            MainActor.assumeIsolated { () -> Result<Value, QueryError> in
                do throws(QueryError) {
                    return .success(try body())
                } catch {
                    return .failure(error)
                }
            }
        }
        return try result.get()
    }

    nonisolated private static func readLine(_ client: Int32) throws(QueryError) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = read(client, &buffer, buffer.count)
            if count < 0 {
                throw .badRequest("Reading the query failed: \(String(cString: strerror(errno))).")
            }
            if count == 0 { break }
            if let newline = buffer[0..<count].firstIndex(of: UInt8(ascii: "\n")) {
                return data + buffer[0..<newline]
            }
            data.append(contentsOf: buffer[0..<count])
            if data.count > maxQueryBytes {
                throw .badRequest("The query is larger than \(maxQueryBytes) bytes.")
            }
        }
        guard !data.isEmpty else { throw .badRequest("The connection closed before sending a query.") }
        return data
    }

    nonisolated private static func write(_ data: Data, to client: Int32) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(client, base + offset, raw.count - offset)
                if written <= 0 {
                    logger.error("Writing a query reply failed: \(String(cString: strerror(errno)), privacy: .public)")
                    return
                }
                offset += written
            }
        }
    }
}

/// Copies the devices a query reads from the main actor.
@MainActor
enum QuerySnapshotBuilder {

    static func capture(for request: QueryRequest) -> QuerySnapshot {
        let logsNote = request.command == .logs ? collectLogs(from: request.device) : nil
        let curlId = request.command == .request ? request.id : nil
        let rules = SecretVisibility.shared.rules
        let curlRules = request.reveal ? nil : rules
        let controllers = SnagController.shared.projectControllers.flatMap(\.deviceControllers)
        let byId = Dictionary(grouping: controllers) { $0.deviceId ?? "" }
        var seen = Set<String>()
        let devices = controllers.compactMap { device -> QuerySnapshot.Device? in
            let id = device.deviceId ?? ""
            guard seen.insert(id).inserted, let group = byId[id] else { return nil }
            return QuerySnapshot.Device(
                id: id,
                name: group.lazy.compactMap(\.deviceName).first ?? "",
                packets: group.flatMap { packets(of: $0, curlFor: curlId, secrets: curlRules) },
                logs: [.logs, .devices].contains(request.command) ? group.flatMap(\.logs) : [])
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let controller = SnagController.shared
        return QuerySnapshot(
            takenAt: Date(), appVersion: version, devices: devices, secrets: rules,
            connectedApps: controller.connectedClients.count,
            isCollectingLogs: controller.isCollectingLogs,
            allowsResend: SettingsManager.shared.allowsResendQueries,
            logsNote: logsNote)
    }

    /// Keeps logs coming after a query for them, and says why some can be missing.
    private static func collectLogs(from device: String?) -> String? {
        let connected = SnagController.shared.projectControllers.flatMap(\.deviceControllers).filter { controller in
            controller.isConnected && (device == nil || controller.deviceName == device
                || controller.deviceId?.caseInsensitiveCompare(device ?? "") == .orderedSame)
        }
        let wereSilent = connected.contains { !$0.isStreamingLogs }
        SnagController.shared.collectLogsForAWhile()
        if connected.isEmpty { return "No matching app is connected to Snag, so no new logs can arrive." }
        if connected.contains(where: \.isLogsPaused) { return "Logs are paused in Snag’s Logs tab." }
        guard wereSilent else { return nil }
        let minutes = Int(SnagController.logCollectionTime / 60)
        return "Snag was not collecting logs until now, so earlier ones are missing. Repeat the action in the app and ask again. Snag keeps collecting for \(minutes) minutes after each query for logs."
    }

    private static func packets(
        of device: SnagDeviceController, curlFor id: String?, secrets: SecretRules?
    ) -> [QuerySnapshot.Packet] {
        device.packets.compactMap { packet in
            guard let info = packet.requestInfo else { return nil }
            return QuerySnapshot.Packet(
                id: packet.id,
                receivedAt: packet.discoveryDate,
                app: packet.project?.projectName,
                bundleId: packet.project?.bundleId,
                info: info,
                curl: packet.id == id ? (secrets.map(info.masked) ?? info).toCurlCommand() : nil)
        }
    }
}
