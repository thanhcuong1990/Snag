import Foundation

/// Asks one app for its screen every second and keeps what changed. The app takes pictures only when asked.
@MainActor
final class StoryRecorder: ObservableObject {

    static let shared = StoryRecorder()

    enum Phase: String, Encodable, Sendable { case idle, recording, finished }

    enum Problem: LocalizedError, Equatable {
        case notConnected, unsupported, isRecording, unsaved

        var errorDescription: String? {
            switch self {
            case .notConnected: "The app is not connected to Snag. Open it and try again.".localized
            case .unsupported: "This app sends no pictures of its screen. It needs the latest Snag SDK, Android 10 or later, and screenshots allowed in its Snag configuration.".localized
            case .isRecording: "A story is being recorded. Stop it first.".localized
            case .unsaved: "The last story is not saved. Save it, or replace it.".localized
            }
        }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var frames: [FlowStory.Frame] = []
    /// Why there are no new pictures, or why the recording ended.
    @Published private(set) var note: String?
    private(set) weak var device: SnagDeviceController?
    private(set) var app = "", deviceName = ""
    private(set) var startedAt = Date()
    private(set) var isSaved = true

    /// What was captured up to the end, so clearing the list later does not change the story.
    private var finishedCalls: [RunComparison.Call] = []
    private var lastHash: String?
    private var lastReply = Date()
    private var loop: Task<Void, Never>?

    static let interval: Duration = .seconds(1)
    static let maxFrames = 300
    static let silenceLimit: TimeInterval = 5

    private let ask: @MainActor (_ clientKey: String, _ knownHash: String?) -> Void

    init(ask: @escaping @MainActor (_ clientKey: String, _ knownHash: String?) -> Void = StoryRecorder.request) {
        self.ask = ask
    }

    private static func request(clientKey: String, knownHash: String?) {
        let packet = SnagPacket()
        packet.control = SnagControl(type: "screenshotRequest", screenshot: ScreenshotMessage(hash: knownHash))
        SnagController.shared.publisher.send(packet: packet, toClientKey: clientKey)
    }

    func start(_ device: SnagDeviceController, app: String, replacesUnsaved: Bool = false) throws(Problem) {
        guard phase != .recording else { throw .isRecording }
        guard isSaved || replacesUnsaved else { throw .unsaved }
        guard device.isConnected, let clientKey = device.clientKey else { throw .notConnected }
        guard device.supportsScreenshots == true else { throw .unsupported }
        self.device = device
        self.app = app
        deviceName = device.deviceName ?? "Unknown Device".localized
        startedAt = Date()
        (frames, finishedCalls, lastHash, note, isSaved) = ([], [], nil, nil, false)
        lastReply = startedAt
        phase = .recording
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.noteSilence()
                self.ask(clientKey, self.lastHash)
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stop() { finish(note: nil) }

    private func finish(note: String?) {
        guard phase == .recording else { return }
        loop?.cancel()
        loop = nil
        finishedCalls = calls
        if let note { self.note = note }
        isSaved = frames.isEmpty
        phase = .finished
    }

    func markSaved() { isSaved = true }

    /// Says why no pictures arrive when the app was closed or stopped answering.
    func noteSilence(now: Date = Date()) {
        guard phase == .recording else { return }
        if device?.isConnected != true {
            note = "The app is not connected. The recording goes on when it is back.".localized
        } else if now.timeIntervalSince(lastReply) >= Self.silenceLimit {
            note = "The app has not answered for %d seconds.".localized(with: Int(now.timeIntervalSince(lastReply)))
        }
    }

    func receive(_ message: ScreenshotMessage, from clientKey: String, now: Date = Date()) {
        guard phase == .recording, device?.clientKey == clientKey else { return }
        lastReply = now
        switch message.status {
        case "taken":
            note = nil
            guard let image = message.image, message.hash != lastHash else { return }
            lastHash = message.hash
            frames.append(FlowStory.Frame(id: frames.count + 1, takenAt: message.takenAt.map(Date.init(timeIntervalSince1970:)) ?? Date(), image: image))
            if frames.count == Self.maxFrames {
                finish(note: "The recording ended, because a story holds at most %d screens.".localized(with: Self.maxFrames))
            }
        case "secure": note = "The app keeps this screen private, so there is no picture of it.".localized
        case "inactive": note = "The app is not on screen.".localized
        default: note = nil
        }
    }

    /// What the app sent since the recording started.
    var calls: [RunComparison.Call] {
        guard phase == .recording else { return finishedCalls }
        return AppRun(device: device, range: RunRange(start: startedAt)).calls(RunFilter())
    }

    /// Makes the story away from the main thread.
    func story() async -> FlowStory {
        let (app, deviceName, startedAt, frames, calls) = (app, deviceName, startedAt, frames, calls)
        let rules = SecretVisibility.shared.rules
        return await Task.detached(priority: .userInitiated) {
            FlowStory(app: app, device: deviceName, startedAt: startedAt, frames: frames, calls: calls, rules: rules)
        }.value
    }
}
