import AppKit
import Combine
import SwiftUI

/// The Compare Runs window: which requests are run A and run B, and how they differ.
@MainActor
final class RunComparisonController: NSObject, ObservableObject {

    static let shared = RunComparisonController()

    @Published var a = AppRun() { didSet { refresh() } }
    @Published var b = AppRun() { didSet { refresh() } }
    @Published var filter = RunFilter() { didSet { refresh() } }
    @Published var showsIgnored = false { didSet { refresh() } }

    enum Subject: String, CaseIterable, Identifiable {
        case requests = "Requests"
        case events = "Analytics"

        var id: Self { self }
    }

    @Published var subject = Subject.requests { didSet { refresh() } }

    @Published private(set) var result: RunComparison?
    @Published private(set) var events: EventComparison?
    /// The analytics events of both runs together.
    @Published private(set) var eventCount = 0
    @Published private(set) var countA = 0
    @Published private(set) var countB = 0

    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private lazy var work = LatestWork { [weak self] in await self?.compare() }

    // MARK: - Opening

    @objc func show(_ sender: Any?) {
        open(with: SnagController.shared.selectedProjectController?.selectedDeviceController)
    }

    /// Compares the latest run of `device` with that of the app used most recently besides it,
    /// or with its own previous run when there is no other app.
    func open(with device: SnagDeviceController?) {
        let window = window ?? makeWindow()
        self.window = window
        if device != nil || a.device == nil || b.device == nil { choose(device) }
        refresh()
        window.makeKeyAndOrderFront(nil)
    }

    private func choose(_ device: SnagDeviceController?) {
        let latest = AppRun.latestDevices
        guard let first = device ?? latest.first else { return }
        let runs = AppRun.runs(of: first)
        if let other = latest.first(where: { $0 !== first }) {
            a = AppRun(device: first, range: runs.first ?? .all)
            b = AppRun(device: other, range: AppRun.runs(of: other).first ?? .all)
        } else {
            a = AppRun(device: first, range: runs.dropFirst().first ?? runs.first ?? .all)
            b = AppRun(device: first, range: runs.first ?? .all)
        }
    }

    func swap() {
        (a, b) = (b, a)
    }

    // MARK: - Result

    func refresh() {
        if window != nil { work.request() }
    }

    private func compare() async {
        let showsIgnored = showsIgnored, filter = subject == .events ? RunFilter(url: filter.url, apiOnly: false) : filter
        let left = a.calls(filter), right = b.calls(filter)
        let secrets = SecretVisibility.shared
        let rules = secrets.rules, reveal = secrets.isRevealed
        switch subject {
        case .requests:
            result = await Task.detached(priority: .userInitiated) {
                RunComparison(a: left, b: right, rules: rules, reveal: reveal, showsIgnored: showsIgnored)
            }.value
        case .events:
            (events, eventCount) = await Task.detached(priority: .userInitiated) {
                let one = AnalyticsEvent.events(in: left, rules: rules, reveal: reveal)
                let other = AnalyticsEvent.events(in: right, rules: rules, reveal: reveal)
                return (EventComparison(a: one, b: other, rules: rules, showsIgnored: showsIgnored), one.count + other.count)
            }.value
        }
        countA = left.count
        countB = right.count
    }

    /// The report, with secrets hidden even while the window shows them.
    func copyReport() {
        if subject == .events {
            let rules = SecretVisibility.shared.rules, filter = RunFilter(url: filter.url, apiOnly: false)
            let left = AnalyticsEvent.events(in: a.calls(filter), rules: rules)
            let right = AnalyticsEvent.events(in: b.calls(filter), rules: rules)
            Pasteboard.copy(EventComparison(a: left, b: right, rules: rules, showsIgnored: showsIgnored).markdown(
                a: .init(source: a.title, requests: left.count), b: .init(source: b.title, requests: right.count)))
            return
        }
        let left = a.calls(filter), right = b.calls(filter)
        let report = RunComparison(a: left, b: right, rules: SecretVisibility.shared.rules, showsIgnored: showsIgnored)
        Pasteboard.copy(report.markdown(
            a: .init(source: a.title, requests: left.count), b: .init(source: b.title, requests: right.count)))
    }

    private func makeWindow() -> NSWindow {
        let controller = SnagController.shared
        controller.packetReceivedPublisher.merge(with: controller.packetUpdatedPublisher)
            .sink { [weak self] _ in self?.packetChanged() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: SnagNotifications.didSelectPacket)
            .merge(with: NotificationCenter.default.publisher(for: SnagNotifications.didChangeSecretVisibility))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.packetChanged() }
            .store(in: &cancellables)

        let window = NSWindow(contentViewController: NSHostingController(rootView: RunComparisonView()))
        window.title = "Compare Runs".localized
        window.setContentSize(NSSize(width: 920, height: 680))
        window.contentMinSize = NSSize(width: 700, height: 400)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("CompareRunsWindow")
        return window
    }

    private func packetChanged() {
        if window?.isVisible == true { refresh() }
    }
}
