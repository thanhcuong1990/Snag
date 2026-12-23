import Foundation

/// A query that lists or changes the conditions apps run under, or the saved sessions.
enum SimulationQuery: Equatable, Sendable {

    struct App: Equatable, Sendable {
        let bundle: String
        let device: String?
    }

    case list
    /// Nil turns it off.
    case badDay(App, BadDay?)
    /// Nil `session` ends the replay.
    case replay(App, session: String?, asksServer: Bool)
    case save(name: String?, RunQuery.Side, url: String?)
    case remove(session: String)

    static let commandNames = ["simulations", "bad_day", "replay", "session_save", "session_remove"]

    /// Nil when the query's command is not one of these.
    static func parse(_ data: Data, now: Date) throws(QueryError) -> SimulationQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String)?.lowercased(), commandNames.contains(command) else { return nil }
        let reader = FieldReader(fields: fields)
        switch command {
        case "simulations":
            try reader.allow([])
            return .list
        case "bad_day":
            try reader.allow(["bundle", "device", "on", "url", "lostPercent", "errorPercent", "statusCodes", "delayMs"])
            let app = try app(reader, command)
            guard try reader.bool("on") ?? true else { return .badDay(app, nil) }
            var day = BadDay(url: try reader.string("url"))
            day.lostPercent = try reader.integer("lostPercent", in: 0...100) ?? 0
            day.errorPercent = try reader.integer("errorPercent", in: 0...100) ?? 0
            day.delayMs = try reader.integer("delayMs", in: 0...BadDay.maxDelayMs) ?? 0
            if let value = fields["statusCodes"] {
                guard let codes = value as? [Int] else { throw .badRequest("“statusCodes” must be a list of numbers, such as [500, 503].") }
                day.statusCodes = codes
            }
            do {
                try day.validate()
            } catch {
                throw .badRequest(error.message)
            }
            return .badDay(app, day)
        case "replay":
            try reader.allow(["bundle", "device", "on", "session", "asksServer"])
            let app = try app(reader, command)
            guard try reader.bool("on") ?? true else { return .replay(app, session: nil, asksServer: false) }
            guard let session = try reader.string("session") else { throw .badRequest("“replay” needs “session”, an id from “simulations”.") }
            return .replay(app, session: session, asksServer: try reader.bool("asksServer") ?? false)
        case "session_save":
            try reader.allow(["name", "bundle", "device", "since", "until", "url"])
            return .save(name: try reader.string("name"), try RunQuery.side("", reader, now: now), url: try reader.string("url"))
        default:
            try reader.allow(["session"])
            guard let session = try reader.string("session") else { throw .badRequest("“session_remove” needs “session”, an id from “simulations”.") }
            return .remove(session: session)
        }
    }

    private static func app(_ reader: FieldReader, _ command: String) throws(QueryError) -> App {
        guard let bundle = try reader.string("bundle") else { throw .badRequest("“\(command)” needs “bundle”, the id of the app.") }
        return App(bundle: bundle, device: try reader.string("device"))
    }
}

/// What every one of these queries returns: what is on, and which sessions there are.
struct SimulationResult: Encodable, Sendable {

    struct Row: Encodable, Sendable {
        let app: String?
        let bundleId: String
        let device: String?
        let deviceId: String
        /// False until the app connects to this run of Snag; the conditions apply once it does.
        let appSeen: Bool
        let badDay: BadDay?
        let badDaySummary: String?
        /// The id of the session that answers the app's requests.
        let replaying: String?
        let asksServer: Bool?
    }

    let on: [Row]
    let sessions: [SavedSession.Info]
    /// The session this query saved.
    var saved: SavedSession.Info?
}

@MainActor
struct SimulationQueryRunner {

    let store: SimulationStore
    let clients: MockQueryRunner

    static func live() -> SimulationQueryRunner { SimulationQueryRunner(store: .shared, clients: .live()) }

    func result(saved: SavedSession.Info? = nil) -> SimulationResult {
        let rows = store.active.values.sorted { $0.target.title < $1.target.title }.map { entry in
            SimulationResult.Row(
                app: entry.target.appName, bundleId: entry.target.bundleId, device: entry.target.deviceName, deviceId: entry.target.deviceId,
                appSeen: clients.client(of: entry.target)?.supportsSimulation != nil,
                badDay: entry.badDay, badDaySummary: entry.badDay?.summary,
                replaying: entry.replay?.session.info.id, asksServer: entry.replay?.asksServer)
        }
        return SimulationResult(on: rows, sessions: store.sessions, saved: saved)
    }

    /// The app a query names. Its SDK must support conditions, except to turn them off.
    func target(_ app: SimulationQuery.App, turningOn: Bool) throws(QueryError) -> MockRule.Target {
        let target = try clients.target(bundle: app.bundle, device: app.device)
        if turningOn, clients.client(of: target)?.supportsSimulation == false {
            throw .badRequest(SimulationStore.unsupportedMessage(target.appName ?? target.bundleId))
        }
        return target
    }

    func set(_ badDay: BadDay?, for app: SimulationQuery.App) throws(QueryError) -> SimulationResult {
        do {
            try store.setBadDay(badDay, for: try target(app, turningOn: badDay != nil))
        } catch let error as QueryError {
            throw error
        } catch {
            throw .badRequest(error.localizedDescription)
        }
        return result()
    }

    func session(_ id: String) throws(QueryError) -> SavedSession.Info {
        guard let info = store.sessions.first(where: { $0.id == id }) else { throw .notFound("No saved session has id “\(id)”.") }
        return info
    }

    func remove(_ id: String) throws(QueryError) -> SimulationResult {
        _ = try session(id)
        do {
            try store.removeSession(id: id)
        } catch {
            throw .badRequest("Snag could not delete the session. \(error.localizedDescription)")
        }
        return result()
    }
}
