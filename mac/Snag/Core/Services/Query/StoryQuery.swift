import Foundation

/// A query that records what is on an app's screen, or returns the recorded story.
enum StoryQuery: Equatable, Sendable {

    case start(bundle: String?, device: String?, replace: Bool)
    case status
    case stop
    case save

    static let commandNames = ["story_start", "story_status", "story_stop", "story_save"]

    /// Nil when the query's command is not one of these.
    static func parse(_ data: Data) throws(QueryError) -> StoryQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String)?.lowercased(), commandNames.contains(command) else { return nil }
        let reader = FieldReader(fields: fields)
        switch command {
        case "story_start":
            try reader.allow(["bundle", "device", "replace"])
            return .start(bundle: try reader.string("bundle"), device: try reader.string("device"), replace: try reader.bool("replace") ?? false)
        default:
            try reader.allow([])
            return command == "story_status" ? .status : command == "story_stop" ? .stop : .save
        }
    }
}

struct StoryReport: Encodable, Sendable {

    struct Row: Encodable, Sendable {
        let number: Int
        /// The picture's path in a saved story.
        let screen: String
        let time: Date
        /// How long it was on screen. Nil for the last one.
        let seconds: Double?
        let items: [FlowStory.Item]
    }

    struct File: Encodable, Sendable {
        let path: String
        let base64: String
    }

    let phase: StoryRecorder.Phase
    let app: String?
    let device: String?
    let note: String?
    let saved: Bool
    let scenes: [Row]
    /// Only for a story that is being saved.
    var files: [File]?

    init(_ story: FlowStory?, phase: StoryRecorder.Phase, note: String?, saved: Bool, withFiles: Bool = false) {
        self.phase = phase
        (app, device) = (story?.app, story?.device)
        self.note = note
        self.saved = saved
        scenes = (story?.scenes ?? []).map {
            Row(number: $0.id, screen: FlowStory.picture($0), time: $0.frame.takenAt, seconds: $0.duration, items: $0.items)
        }
        files = withFiles ? story?.files.map { File(path: $0.path, base64: $0.data.base64EncodedString()) } : nil
    }
}

@MainActor
extension StoryQuery {

    /// What the reply needs from the main actor.
    struct Outcome: Sendable {
        let frames: [FlowStory.Frame]
        let calls: [RunComparison.Call]
        let app: String, device: String
        let startedAt: Date
        let rules: SecretRules
        let phase: StoryRecorder.Phase
        let note: String?
        let isSaved: Bool

        nonisolated func report(withFiles: Bool) -> StoryReport {
            let story = phase == .idle ? nil : FlowStory(app: app, device: device, startedAt: startedAt, frames: frames, calls: calls, rules: rules)
            return StoryReport(story, phase: phase, note: note, saved: isSaved, withFiles: withFiles)
        }
    }

    func perform(with recorder: StoryRecorder) throws(QueryError) -> Outcome {
        switch self {
        case .start(let bundle, let device, let replace):
            let source = try Self.source(bundle: bundle, device: device)
            do {
                try recorder.start(source.device, app: source.project.projectName ?? bundle ?? "Unknown", replacesUnsaved: replace)
            } catch .unsaved {
                throw .badRequest("The last story is not saved. Save it with story_save, or pass “replace”.")
            } catch {
                throw .badRequest(error.localizedDescription)
            }
        case .status: break
        case .stop:
            guard recorder.phase == .recording else { throw .badRequest("No story is being recorded.") }
            recorder.stop()
        case .save:
            guard recorder.phase == .finished, !recorder.frames.isEmpty else {
                throw .badRequest(recorder.phase == .recording ? "Stop the recording first." : "There is no recorded story to save.")
            }
            recorder.markSaved()
        }
        return Outcome(
            frames: recorder.frames, calls: recorder.calls, app: recorder.app, device: recorder.deviceName, startedAt: recorder.startedAt,
            rules: SecretVisibility.shared.rules, phase: recorder.phase, note: recorder.note, isSaved: recorder.isSaved)
    }

    private static func source(bundle: String?, device: String?) throws(QueryError) -> AppRun.Source {
        let found = AppRun.sources.filter { source in
            source.device.isConnected && (bundle == nil || source.project.bundleId == bundle)
                && (device == nil || source.device.deviceName == device || source.device.deviceId?.caseInsensitiveCompare(device ?? "") == .orderedSame)
        }
        guard let first = found.first else { throw .notFound("No connected app matches. Open the app, and check snag_devices.") }
        guard found.count == 1 else {
            let names = found.map { "\($0.project.bundleId ?? "?") on \($0.device.deviceName ?? "?") (\($0.device.deviceId ?? "?"))" }.joined(separator: "; ")
            throw .badRequest("Several apps match: \(names). Pass “bundle” and “device”, a name or an id.")
        }
        return first
    }
}
