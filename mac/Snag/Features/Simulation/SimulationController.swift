import AppKit
import Combine
import SwiftUI

/// The Test Conditions window: makes one app's requests fail or slow, or answers them from a saved session.
@MainActor
final class SimulationController: NSObject, ObservableObject {

    static let shared = SimulationController()

    enum Tab: String, CaseIterable, Identifiable {
        case badDay = "Bad Day"
        case replay = "Replay"

        var id: Self { self }
    }

    @Published var tab = Tab.badDay { didSet { refresh() } }
    @Published var run = AppRun() {
        didSet {
            refresh()
            if run.device !== oldValue.device { loadDraft() }
        }
    }
    @Published var draft = BadDayDraft()
    @Published var asksServer = false
    @Published private(set) var count = 0
    @Published private(set) var isBusy = false
    /// Why the last action failed.
    @Published private(set) var problem: String?

    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private lazy var work = LatestWork { [weak self] in self?.updateCount() }
    private let store = SimulationStore.shared

    // MARK: - Opening

    @objc func showBadDay(_ sender: Any?) { open(.badDay) }
    @objc func showReplay(_ sender: Any?) { open(.replay) }

    func open(_ tab: Tab, device: SnagDeviceController? = nil) {
        let window = window ?? makeWindow()
        self.window = window
        let onScreen = SnagController.shared.selectedProjectController?.selectedDeviceController
        if let chosen = device ?? onScreen ?? (run.device == nil ? AppRun.sources.first?.device : nil), chosen !== run.device {
            run = AppRun(device: chosen, range: AppRun.runs(of: chosen).first ?? .all)
        }
        self.tab = tab
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - The chosen app

    var target: MockRule.Target? {
        guard let source = run.source, let bundleId = source.project.bundleId, let deviceId = source.device.deviceId else { return nil }
        return MockRule.Target(
            bundleId: bundleId, deviceId: deviceId, appName: source.project.projectName, deviceName: source.device.deviceName)
    }

    var active: SimulationStore.Active? { target?.clientKey.flatMap { store.active[$0] } }

    private func loadDraft() {
        problem = nil
        if let badDay = active?.badDay { draft = BadDayDraft(badDay) }
        if let replay = active?.replay { asksServer = replay.asksServer }
    }

    // MARK: - Actions

    func turnOnBadDay() {
        perform { target in try self.store.setBadDay(self.draft.makeBadDay(), for: target) }
    }

    func turnOffBadDay() {
        perform { target in try self.store.setBadDay(nil, for: target) }
    }

    func stopReplay() {
        perform { target in self.store.setReplay(nil, for: target) }
    }

    func delete(_ session: SavedSession.Info) {
        perform { _ in try self.store.removeSession(id: session.id) }
    }

    private func perform(_ action: (MockRule.Target) throws -> Void) {
        guard let target else { return }
        do {
            try action(target)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    func saveSession() {
        guard let source = run.source, !isBusy else { return }
        let calls = run.calls(RunFilter(apiOnly: false)), files = store.files
        let app = source.project.projectName, bundleId = source.project.bundleId
        let name = Self.name(app: app ?? bundleId)
        inBackground {
            let session = try SavedSession(name: name, app: app, bundleId: bundleId, calls: calls)
            try files.write(session)
            return session.info
        } then: { [store] in store.add($0) }
    }

    func replay(_ info: SavedSession.Info) {
        guard let target, !isBusy else { return }
        let files = store.files, asksServer = asksServer
        inBackground {
            SavedSession(info: info, entries: try files.entries(of: info.id))
        } then: { [store] in store.setReplay(.init(session: $0, asksServer: asksServer), for: target) }
    }

    /// Reads and writes bodies away from the main thread.
    private func inBackground<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value, then: @escaping (Value) -> Void
    ) {
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                then(try await Task.detached(priority: .userInitiated, operation: work).value)
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    nonisolated static func name(app: String?, now: Date = Date()) -> String {
        "\(app ?? "Session"), \(now.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: - Window

    private func refresh() {
        if window != nil { work.request() }
    }

    private func updateCount() {
        count = run.calls(RunFilter(apiOnly: false)).count
    }

    private func makeWindow() -> NSWindow {
        SnagController.shared.packetReceivedPublisher
            .filter { [weak self] in $0.requestInfo != nil && $0.clientKey == self?.run.device?.clientKey }
            .sink { [weak self] _ in if self?.window?.isVisible == true { self?.refresh() } }
            .store(in: &cancellables)
        let window = NSWindow(contentViewController: NSHostingController(rootView: SimulationView()))
        window.title = "Test Conditions".localized
        window.setContentSize(NSSize(width: 720, height: 520))
        window.contentMinSize = NSSize(width: 600, height: 420)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("TestConditionsWindow")
        return window
    }
}

/// Bad day settings as text the user can edit.
struct BadDayDraft: Equatable {

    var delay = "800"
    var lost = "10"
    var errors = "10"
    var codes = "500, 503"
    var url = ""

    struct Preset: Identifiable {
        let name: String
        let icon: String
        let badDay: BadDay
        var id: String { name }
    }

    static let presets = [
        Preset(name: "Slow", icon: "tortoise", badDay: BadDay(delayMs: 3_000)),
        Preset(name: "Unreliable", icon: "wifi.exclamationmark", badDay: BadDay(lostPercent: 25, delayMs: 800)),
        Preset(name: "Server Errors", icon: "exclamationmark.icloud", badDay: BadDay(errorPercent: 50, statusCodes: [500, 502, 503])),
        Preset(name: "Rate Limits", icon: "gauge.with.dots.needle.100percent", badDay: BadDay(errorPercent: 50, statusCodes: [429])),
        Preset(name: "Offline", icon: "wifi.slash", badDay: BadDay(lostPercent: 100)),
    ]

    init() {}

    init(_ badDay: BadDay) {
        delay = String(badDay.delayMs)
        lost = String(badDay.lostPercent)
        errors = String(badDay.errorPercent)
        codes = badDay.statusCodes.map(String.init).joined(separator: ", ")
        url = badDay.url ?? ""
    }

    func makeBadDay() throws(BadDay.Problem) -> BadDay {
        func number(_ text: String, _ name: String) throws(BadDay.Problem) -> Int {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else {
                throw BadDay.Problem(message: "\(name) must be a whole number.")
            }
            return value
        }
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var badDay = BadDay(url: address.isEmpty ? nil : address)
        badDay.delayMs = try number(delay, "The delay")
        badDay.lostPercent = try number(lost, "Lost connections")
        badDay.errorPercent = try number(errors, "Server errors")
        for code in codes.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            badDay.statusCodes.append(try number(String(code), "Each status code"))
        }
        try badDay.validate()
        return badDay
    }
}
