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
    /// The file that runs are checked against, until Snag quits, because it belongs to one flow.
    @Published private(set) var baselineURL: URL? { didSet { refresh() } }
    /// A spec is being drafted.
    @Published private(set) var isDrafting = false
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
            let wholeRun = run.calls(RunFilter(apiOnly: false)), baselineURL = baselineURL
            let changes = APIChangeWatcher.shared.isOn ? shownChanges.filter { run.range.contains($0.time) } : nil
            flow = await Task.detached(priority: .userInitiated) {
                FlowCheck(
                    calls, rules: rules, spec: spec, changes: changes,
                    baseline: Self.baseline(at: baselineURL, for: wholeRun), localize: \.localized)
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

    nonisolated private static func baseline(at url: URL?, for calls: [RunComparison.Call]) -> FlowCheck.Baseline {
        guard let url else { return .none }
        do {
            return .checked(BaselineCheck(calls, baseline: try FlowBaseline(data: Data(contentsOf: url)), localize: \.localized))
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

    func chooseBaseline() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.directoryURL = baselineURL?.deletingLastPathComponent()
        panel.prompt = "Choose".localized
        panel.message = "Choose a baseline that Snag saved from a good run of this flow.".localized
        if panel.runModal() == .OK { baselineURL = panel.url }
    }

    func forgetBaseline() { baselineURL = nil }

    /// Saves the run as the file that later runs are checked against, and checks against it from now on.
    func saveBaseline() {
        let calls = run.calls(RunFilter(apiOnly: false)), url = search, failed = flow?.problems ?? 0
        Task {
            do {
                let baseline = try await Task.detached(priority: .userInitiated) { try FlowBaseline(calls, name: "", url: url) }.value
                save(baseline, failed: failed)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func save(_ baseline: FlowBaseline, failed: Int) {
        let panel = NSSavePanel()
        panel.title = "Save Baseline".localized
        panel.message = "%1$d endpoints and %2$d events, with names and types but no values.".localized(with: baseline.requests.count, baseline.events.count)
            + (failed == 0 ? "" : " " + "Some checks of this run failed, so it may not be a good one.".localized)
        panel.allowedContentTypes = [.json]
        panel.directoryURL = baselineURL?.deletingLastPathComponent()
        panel.nameFieldStringValue = baselineURL?.lastPathComponent ?? "flow-baseline.json"
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.write(baseline, to: url) }
        }
    }

    private func write(_ baseline: FlowBaseline, to url: URL) {
        do {
            var baseline = baseline
            baseline.name = url.deletingPathExtension().lastPathComponent
            if FileManager.default.fileExists(atPath: url.path) {
                baseline = baseline.keepingOptional(of: try FlowBaseline(data: Data(contentsOf: url)))
            }
            try baseline.data().write(to: url, options: .atomic)
            baselineURL = url
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Saves the run as a unit test that needs no network.
    func saveTest(_ language: FlowTest.Language) {
        let calls = run.calls(RunFilter(url: search)), rules = SecretVisibility.shared.rules
        Task {
            do {
                let test = try await Task.detached(priority: .userInitiated) { try FlowTest(calls, language: language, rules: rules) }.value
                save(test)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func save(_ test: FlowTest) {
        let panel = NSSavePanel()
        panel.title = "Save as Test".localized
        let left = test.skipped == 0 ? "" : " " + "%d requests without a complete answer, or whose answer Snag changed, are left out.".localized(with: test.skipped)
        panel.message = "A folder with a test and %d recorded answers. Tokens, passwords and cookies are hidden.".localized(with: test.calls) + left
        panel.nameFieldStringValue = "RecordedFlow"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                // The panel asked before replacing. The old folder goes to the Trash, because it can hold edited tests.
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                try test.write(to: url)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    /// Writes the endpoints that the chosen spec does not have, or all of them when none is chosen, to a file.
    func draftSpec() {
        guard !isDrafting else { return }
        isDrafting = true
        let calls = run.calls(RunFilter(url: search)), title = run.source?.project.projectName ?? "API", specURL = specURL
        Task {
            defer { isDrafting = false }
            do {
                let draft = try await Task.detached(priority: .userInitiated) {
                    SpecDraft(calls, title: title, missingFrom: try specURL.map { try OpenAPISpecFile.shared.load($0).spec })
                }.value
                if draft.endpoints.isEmpty { nothingToDraft(hasSpec: specURL != nil) } else { save(draft) }
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func nothingToDraft(hasSpec: Bool) {
        let alert = NSAlert()
        alert.messageText = "Nothing to draft".localized
        alert.informativeText = hasSpec
            ? "The spec already has every endpoint the app called on its servers.".localized
            : "Snag has no answered API request from this app yet.".localized
        alert.runModal()
    }

    private func save(_ draft: SpecDraft) {
        let panel = NSSavePanel()
        panel.title = "Save Draft".localized
        panel.message = (draft.endpoints.count == 1 ? "1 endpoint, with names and types but no values. Review it before you use it.".localized
            : "%d endpoints, with names and types but no values. Review them before you use them.".localized(with: draft.endpoints.count))
        panel.allowedContentTypes = [.yaml]
        panel.nameFieldStringValue = "openapi-draft.yaml"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try draft.yaml.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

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
