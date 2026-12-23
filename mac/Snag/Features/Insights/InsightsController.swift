import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The Insights window: what Snag concludes from the requests of one app.
@MainActor
final class InsightsController: NSObject, ObservableObject {

    static let shared = InsightsController()

    enum Tab: String, CaseIterable, Identifiable {
        case flow = "Flow Check"
        case check = "Traffic Check"
        case changes = "API Changes"
        case spec = "API Spec"
        case events = "Analytics"

        var id: Self { self }
    }

    @Published var tab = Tab.flow { didSet { refresh() } }
    @Published var run = AppRun() { didSet { refresh() } }
    /// Text the URL, or the name or a property of an event, contains.
    @Published var search = "" { didSet { refresh() } }

    @Published private(set) var flow: FlowCheck?
    @Published private(set) var check: TrafficCheck?
    @Published private(set) var events: [AnalyticsEvent]?
    @Published private(set) var specCheck: SpecCheck?
    /// Whether the API Spec tab lists fields that the spec does not have.
    @Published var showsExtraFields = UserDefaults.standard.bool(forKey: SnagConstants.showsExtraFieldsKey) {
        didSet { UserDefaults.standard.set(showsExtraFields, forKey: SnagConstants.showsExtraFieldsKey) }
    }
    /// Why the spec could not be read.
    @Published private(set) var specProblem: String?
    @Published private(set) var specURL = SpecCheck.chosenFile {
        didSet {
            UserDefaults.standard.set(specURL?.path, forKey: SnagConstants.apiSpecPathKey)
            (specCheck, specProblem) = (nil, nil)
            refresh()
        }
    }
    @Published private(set) var count = 0

    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private let specChecker = SpecChecker()
    private lazy var work = LatestWork { [weak self] in await self?.update() }

    // MARK: - Opening

    @objc func showFlow(_ sender: Any?) { open(.flow) }
    @objc func showCheck(_ sender: Any?) { open(.check) }
    @objc func showChanges(_ sender: Any?) { open(.changes) }
    @objc func showSpec(_ sender: Any?) { open(.spec) }
    @objc func showEvents(_ sender: Any?) { open(.events) }

    /// Looks at `device`, or at the one on screen, or keeps the app chosen before.
    func open(_ tab: Tab, device: SnagDeviceController? = nil) {
        let window = window ?? makeWindow()
        self.window = window
        let onScreen = SnagController.shared.selectedProjectController?.selectedDeviceController
        if let chosen = device ?? onScreen ?? (run.device == nil ? AppRun.latestDevices.first : nil), chosen !== run.device {
            run = AppRun(device: chosen)
        }
        self.tab = tab
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Result

    private func refresh() {
        if window != nil { work.request() }
    }

    private func update() async {
        let secrets = SecretVisibility.shared
        let rules = secrets.rules, reveal = secrets.isRevealed, search = search, run = run
        switch tab {
        case .flow:
            let calls = run.calls(RunFilter(url: search, apiOnly: false))
            count = calls.count
            let spec = await flowSpec(calls)
            let changes = APIChangeWatcher.shared.isOn ? shownChanges.filter { run.range.contains($0.time) } : nil
            flow = await Task.detached(priority: .userInitiated) {
                FlowCheck(calls, rules: rules, spec: spec, changes: changes, localize: \.localized)
            }.value
        case .check:
            let calls = run.calls(RunFilter(url: search, apiOnly: false))
            check = await Task.detached(priority: .userInitiated) { TrafficCheck(calls, rules: rules) }.value
            count = calls.count
        case .events:
            let calls = run.calls(RunFilter(apiOnly: false))
            events = await Task.detached(priority: .userInitiated) {
                AnalyticsEvent.events(in: calls, rules: rules, reveal: reveal).filter { $0.matches(search) }.reversed()
            }.value
            count = calls.count
        case .changes:
            count = run.calls(RunFilter(apiOnly: false)).count
        case .spec:
            let calls = run.calls(RunFilter(apiOnly: false))
            count = calls.count
            guard let url = specURL else { return }
            do {
                let check = try await specChecker.check(calls, with: url)
                guard url == specURL else { return }
                (specCheck, specProblem) = (check, nil)
            } catch {
                guard url == specURL else { return }
                (specCheck, specProblem) = (nil, error.localizedDescription)
            }
        }
    }

    private func flowSpec(_ calls: [RunComparison.Call]) async -> FlowCheck.Spec {
        guard let specURL else { return .none }
        do {
            return .checked(try await specChecker.check(calls, with: specURL))
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// The findings whose endpoint or field contains the search text.
    var shownSpecFindings: [SpecCheck.Finding] {
        (specCheck?.findings ?? []).filter { ($0.mismatch.kind.canBreak || showsExtraFields) && $0.matches(search) }
    }

    func chooseSpec() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.yaml, .json]
        panel.directoryURL = specURL?.deletingLastPathComponent()
        panel.prompt = "Choose".localized
        panel.message = "Choose an OpenAPI 3 spec, bundled into one YAML or JSON file.".localized
        if panel.runModal() == .OK { specURL = panel.url }
    }

    func forgetSpec() { specURL = nil }

    /// The report of the open tab, with secrets hidden even while the window shows them.
    func copyReport() {
        let rules = SecretVisibility.shared.rules
        switch tab {
        case .flow:
            if let flow { Pasteboard.copy(flow.markdown(source: run.title, requests: count)) }
        case .check:
            Pasteboard.copy(TrafficCheck(run.calls(RunFilter(url: search, apiOnly: false)), rules: rules).markdown(source: run.title))
        case .events:
            let events = AnalyticsEvent.events(in: run.calls(RunFilter(apiOnly: false)), rules: rules).filter { $0.matches(search) }
            Pasteboard.copy(AnalyticsEvent.markdown(events, source: run.title))
        case .changes:
            Pasteboard.copy(APIChange.markdown(shownChanges, source: run.title))
        case .spec:
            guard let specCheck, let specURL else { return }
            Pasteboard.copy(specCheck.markdown(shownSpecFindings, source: run.title, spec: specURL.lastPathComponent))
        }
    }

    var shownChanges: [APIChange] {
        let bundleId = run.source?.project.bundleId
        return APIChangeWatcher.shared.changes.filter { change in
            change.bundleId == bundleId && (search.isEmpty || change.endpoint.name.localizedCaseInsensitiveContains(search)
                || change.path.localizedCaseInsensitiveContains(search))
        }
    }

    private func makeWindow() -> NSWindow {
        let controller = SnagController.shared
        controller.packetReceivedPublisher.merge(with: controller.packetUpdatedPublisher)
            .filter { [weak self] in $0.requestInfo != nil && $0.clientKey == self?.run.device?.clientKey }
            .sink { [weak self] _ in self?.requestsChanged() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: SnagNotifications.didSelectPacket)
            .merge(with: NotificationCenter.default.publisher(for: SnagNotifications.didChangeSecretVisibility))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.requestsChanged() }
            .store(in: &cancellables)

        let window = NSWindow(contentViewController: NSHostingController(rootView: InsightsView()))
        window.title = "Insights".localized
        window.setContentSize(NSSize(width: 900, height: 660))
        window.contentMinSize = NSSize(width: 680, height: 400)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("InsightsWindow")
        return window
    }

    private func requestsChanged() {
        if window?.isVisible == true { refresh() }
    }
}

/// Opens Insights and shows how many responses changed in a way that can break an app.
struct InsightsButton: View {
    @ObservedObject private var watcher = APIChangeWatcher.shared

    var body: some View {
        HStack(spacing: 0) {
            ToolbarIconButton(title: title, icon: "stethoscope", isOn: watcher.unseen > 0) {
                InsightsController.shared.open(watcher.unseen > 0 ? .changes : .flow)
            }
            if watcher.unseen > 0 {
                Text("\(watcher.unseen)")
                    .font(.snag(.label, .medium))
                    .foregroundStyle(Color.snagAccent)
                    .accessibilityHidden(true)
            }
        }
    }

    private var title: String {
        switch watcher.unseen {
        case 0: "Insights".localized
        case 1: "1 new API change".localized
        default: "%d new API changes".localized(with: watcher.unseen)
        }
    }
}
