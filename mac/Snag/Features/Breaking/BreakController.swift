import AppKit
import SwiftUI

/// The Break My App window: which response to change and how, and what the app did with each change.
@MainActor
final class BreakController: NSObject, ObservableObject {

    static let shared = BreakController()

    @Published private(set) var source: BreakRun.Source?
    @Published var changes = BreakCase.Change.common { didSet { list() } }
    @Published var field = "" { didSet { list() } }
    @Published var settleSeconds = BreakRun.defaultSettleSeconds
    /// What a start would try. Nil while Snag works it out.
    @Published private(set) var planned: [BreakCase]?
    /// Why the chosen request or the last action does not work.
    @Published private(set) var problem: String?
    /// Results of the last run stay until another request is chosen or a run starts.
    @Published private(set) var showsResults = false

    private var window: NSWindow?
    private var listing: Task<Void, Never>?
    private let run = BreakRun.shared

    @objc func show(_ sender: Any?) {
        if source == nil, !run.isOn, let packet = SnagController.shared.currentSelectedPacket, packet.requestInfo != nil { choose(packet) }
        if run.phase != .idle, source == nil || run.isOn { showsResults = true }
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func open(_ packet: SnagPacket) {
        if !run.isOn { choose(packet) }
        show(nil)
    }

    private func choose(_ packet: SnagPacket) {
        showsResults = false
        do {
            source = try BreakRun.source(of: packet)
            problem = nil
        } catch {
            source = nil
            problem = error.message
        }
        list()
    }

    /// A response can hold thousands of values, so another thread goes through them.
    private func list() {
        listing?.cancel()
        planned = nil
        guard let source else { return }
        let changes = changes, text = field.trimmingCharacters(in: .whitespaces)
        listing = Task {
            let found = await Task.detached(priority: .userInitiated) {
                BreakCase.cases(for: source.value, changes: changes, field: text.isEmpty ? nil : text)
            }.value
            if !Task.isCancelled { planned = found }
        }
    }

    func start() {
        guard let source, let planned else { return }
        do {
            try run.start(source, cases: planned, limit: BreakRun.defaultLimit, settle: .seconds(settleSeconds))
            problem = nil
            showsResults = true
        } catch { problem = error.message }
    }

    /// Back to the choices, for another run on the same response.
    func startOver() {
        source = source ?? run.source
        showsResults = false
        list()
    }

    func markWrong() {
        let alert = NSAlert()
        alert.messageText = "What looks wrong?".localized
        alert.informativeText = "Snag adds your note to the change the app got last.".localized
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "The price shows as NaN".localized
        alert.accessoryView = input
        alert.addButton(withTitle: "Add".localized)
        alert.addButton(withTitle: "Cancel".localized)
        alert.window.initialFirstResponder = input
        // The change on screen now, because the run goes on while the alert is open.
        let id = run.phase == .watching ? run.current : run.results.keys.max()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let note = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try run.mark(id, note: note.isEmpty ? nil : note)
            problem = nil
        } catch { problem = error.message }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: BreakView()))
        window.title = "Break My App".localized
        window.setContentSize(NSSize(width: 720, height: 560))
        window.contentMinSize = NSSize(width: 600, height: 420)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("BreakWindow")
        return window
    }
}
