import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The Flow Story window: records what is on an app's screen beside what the app sends.
@MainActor
final class StoryController: NSObject, ObservableObject {

    static let shared = StoryController()

    @Published private(set) var story: FlowStory?
    @Published var run = AppRun()
    @Published private(set) var problem: String?

    let recorder = StoryRecorder.shared
    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private lazy var work = LatestWork { [weak self] in await self?.update() }

    @objc func show(_ sender: Any?) {
        if run.device == nil {
            let onScreen = SnagController.shared.selectedProjectController?.selectedDeviceController
            run = AppRun(device: onScreen ?? AppRun.sources.first { $0.device.isConnected }?.device)
        }
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        work.request()
    }

    func start() {
        guard let source = run.source else { return }
        do {
            try recorder.start(source.device, app: source.project.projectName ?? "Unknown", replacesUnsaved: recorder.isSaved || confirmsReplacing())
            problem = nil
        } catch .unsaved {
            // The user kept the story.
        } catch {
            problem = error.localizedDescription
        }
    }

    private func confirmsReplacing() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace the last story?".localized
        alert.informativeText = "It is not saved, and a new recording removes it.".localized
        alert.addButton(withTitle: "Replace".localized).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel".localized)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func update() async {
        story = recorder.phase == .idle ? nil : await recorder.story()
    }

    func save() {
        let recorder = recorder
        Task {
            let story = await recorder.story()
            let panel = NSSavePanel()
            panel.title = "Save Story".localized
            panel.message = "One page with every picture in it. Tokens and passwords are hidden in requests, but pictures show what was on the screen.".localized
            panel.allowedContentTypes = [.html]
            panel.nameFieldStringValue = "\(story.app) story.html".replacing("/", with: "-")
            guard await panel.begin() == .OK, let url = panel.url else { return }
            do {
                try await Task.detached { try Data(story.html(inlinesPictures: true).utf8).write(to: url, options: .atomic) }.value
                recorder.markSaved()
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func makeWindow() -> NSWindow {
        let controller = SnagController.shared
        controller.packetReceivedPublisher.merge(with: controller.packetUpdatedPublisher)
            .filter { [weak self] in $0.requestInfo != nil && $0.clientKey == self?.recorder.device?.clientKey }
            .sink { [weak self] _ in self?.changed() }
            .store(in: &cancellables)
        recorder.objectWillChange
            .sink { [weak self] _ in self?.changed() }
            .store(in: &cancellables)

        let window = NSWindow(contentViewController: NSHostingController(rootView: StoryView()))
        window.title = "Flow Story".localized
        window.setContentSize(NSSize(width: 820, height: 680))
        window.contentMinSize = NSSize(width: 600, height: 400)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("StoryWindow")
        return window
    }

    private func changed() {
        if window?.isVisible == true { work.request() }
    }
}
