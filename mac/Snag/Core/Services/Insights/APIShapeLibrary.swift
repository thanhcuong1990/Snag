import Foundation

/// Learns the shape of every endpoint's responses and keeps it between runs of Snag.
actor APIShapeLibrary {

    struct Response: Sendable {
        let id: String
        let bundleId: String
        let app: String?
        let info: SnagRequestInfo
        let time: Date
    }

    private struct Key: Codable, Hashable {
        let bundleId: String
        let endpoint: RunComparison.Endpoint
    }

    private struct File: Codable {
        struct Entry: Codable {
            let key: Key
            let shape: APIShape
            let used: Date
        }
        var entries: [Entry]
        var changes: [APIChange]
    }

    private let url: URL
    private var shapes: [Key: (shape: APIShape, used: Date)] = [:]
    private var changes: [APIChange] = []
    private var isLoaded = false
    /// False when the file could not be read, so saving does not replace it.
    private var canSave = true
    private var saving: Task<Void, any Error>?

    static let maxChanges = 200
    static let maxEndpoints = 500
    static let maxBodyBytes = 2 * 1_048_576
    private static let saveDelay: Duration = .seconds(10)

    init(url: URL) {
        self.url = url
    }

    /// The changes kept from earlier runs, newest first.
    func load() throws -> [APIChange] {
        guard !isLoaded else { return changes }
        isLoaded = true
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            for entry in file.entries { shapes[entry.key] = (entry.shape, entry.used) }
            changes = file.changes
        } catch {
            canSave = false
            throw error
        }
        return changes
    }

    /// The changes this response shows. Learns from it, so each change is reported once.
    func learn(_ response: Response) -> [APIChange] {
        guard let body = response.info.responseData.flatMap({ Data(base64Encoded: $0) }), let value = JSONValue(data: body) else { return [] }
        let key = Key(bundleId: response.bundleId, endpoint: RunComparison.Endpoint(response.info))
        let shape = APIShape(value)
        guard let differences = shapes[key]?.shape.differences(in: shape) else {
            shapes[key] = (shape, response.time)
            return []
        }
        let found = differences.map {
            APIChange(
                id: UUID(), kind: $0.kind, bundleId: response.bundleId, app: response.app, endpoint: key.endpoint,
                path: $0.path, before: $0.before, after: $0.after, requestId: response.id, time: response.time)
        }
        shapes[key]?.shape.merge(shape)
        shapes[key]?.used = response.time
        changes = Array((found + changes).prefix(Self.maxChanges))
        return found
    }

    func clearChanges() { changes = [] }

    /// Forgets the changes and everything learned.
    func forgetAll() throws {
        saving?.cancel()
        saving = nil
        shapes = [:]
        changes = []
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        canSave = true
    }

    /// Saves shortly after the first of a series of changes.
    func saveSoon(failed: @escaping @Sendable (any Error) -> Void) {
        guard canSave, saving == nil else { return }
        saving = Task {
            do {
                try await Task.sleep(for: Self.saveDelay)
            } catch {
                return
            }
            saving = nil
            do { try save() } catch { failed(error) }
        }
    }

    func save() throws {
        guard canSave, isLoaded else { return }
        if shapes.count > Self.maxEndpoints {
            for old in shapes.sorted(by: { $0.value.used < $1.value.used }).prefix(shapes.count - Self.maxEndpoints) { shapes[old.key] = nil }
        }
        let file = File(entries: shapes.map { .init(key: $0.key, shape: $0.value.shape, used: $0.value.used) }, changes: changes)
        try PrivateFolder.create(url.deletingLastPathComponent())
        try JSONEncoder().encode(file).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Watches responses as they arrive and lists the ones that break with earlier ones.
@MainActor
final class APIChangeWatcher: ObservableObject {

    static let shared = APIChangeWatcher(
        library: APIShapeLibrary(url: CaptureControl.supportDirectory.appendingPathComponent("API/shapes.json")))

    /// Newest first.
    @Published private(set) var changes: [APIChange] = []
    /// Changes that can break an app and were not on screen yet.
    @Published private(set) var unseen = 0
    /// Why what Snag learned could not be read or saved.
    @Published private(set) var problem: String?
    @Published var isOn = !UserDefaults.standard.bool(forKey: SnagConstants.ignoresAPIChangesKey) {
        didSet { UserDefaults.standard.set(!isOn, forKey: SnagConstants.ignoresAPIChangesKey) }
    }

    private let library: APIShapeLibrary
    private let responses: AsyncStream<APIShapeLibrary.Response>.Continuation

    init(library: APIShapeLibrary) {
        self.library = library
        let (stream, continuation) = AsyncStream.makeStream(of: APIShapeLibrary.Response.self, bufferingPolicy: .bufferingNewest(200))
        responses = continuation
        let saveFailed: @Sendable (any Error) -> Void = { [weak self] error in
            Task { @MainActor in self?.report(error) }
        }
        // Off the main thread, since waking it for every response makes the request list update more often.
        Task.detached { [weak self] in
            do {
                let earlier = try await library.load()
                await self?.show(earlier)
            } catch {
                await self?.report(error)
            }
            // One at a time, so a burst of requests does not take every core.
            for await response in stream {
                let found = await library.learn(response)
                if !found.isEmpty { await self?.add(found) }
                await library.saveSoon(failed: saveFailed)
            }
        }
    }

    private func show(_ earlier: [APIChange]) { changes = earlier }

    func record(_ packet: SnagPacket) {
        guard isOn, let info = packet.requestInfo, let bundleId = packet.project?.bundleId, info.endDate != nil,
              !info.isSimulated, info.resentFrom == nil, let code = info.statusCode.flatMap({ Int($0) }), (200..<300).contains(code),
              info.responseData != nil, !info.isResponseBodyIncomplete, info.responseDataByteCount <= APIShapeLibrary.maxBodyBytes,
              info.responseContentType?.lowercased().contains("json") == true else { return }
        responses.yield(.init(
            id: packet.id, bundleId: bundleId, app: packet.project?.projectName, info: info, time: packet.discoveryDate))
    }

    private func add(_ found: [APIChange]) {
        changes = Array((found + changes).prefix(APIShapeLibrary.maxChanges))
        unseen += found.count(where: \.kind.canBreak)
    }

    func markSeen() {
        if unseen > 0 { unseen = 0 }
    }

    func clear() {
        changes = []
        unseen = 0
        Task {
            await library.clearChanges()
            do { try await library.save() } catch { report(error) }
        }
    }

    /// Starts learning from nothing.
    func forgetAll() {
        changes = []
        unseen = 0
        Task {
            do {
                try await library.forgetAll()
                problem = nil
            } catch {
                report(error)
            }
        }
    }

    func save() async {
        do { try await library.save() } catch { report(error) }
    }

    private func report(_ error: any Error) {
        problem = error.localizedDescription
        Log.persistence.error("API shapes: \(error.localizedDescription, privacy: .public)")
    }
}
