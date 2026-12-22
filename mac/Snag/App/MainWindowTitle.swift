import AppKit
import Combine

/// Names the app and device on screen in the window's title bar.
@MainActor
final class MainWindowTitle {
    private weak var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    init(window: NSWindow) {
        self.window = window
        let center = NotificationCenter.default
        let changes: [AnyPublisher<Void, Never>] = [
            SnagController.shared.$route.map { _ in }.eraseToAnyPublisher(),
            center.publisher(for: SnagNotifications.didSelectProject).map { _ in }.eraseToAnyPublisher(),
            center.publisher(for: SnagNotifications.didSelectDevice).map { _ in }.eraseToAnyPublisher(),
            center.publisher(for: .languageDidChange).map { _ in }.eraseToAnyPublisher()
        ]
        // Published values are sent before they are set.
        Publishers.MergeMany(changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
            .store(in: &cancellables)
        update()
    }

    private func update() {
        let controller = SnagController.shared
        let project = controller.selectedProjectController
        let (title, subtitle): (String, String) = switch controller.route {
        case .compose: ("Composer".localized, "")
        case .saved: ("Saved Requests".localized, "")
        case .network, .logs: (project?.projectName ?? "Snag", project?.selectedDeviceController?.deviceName ?? "")
        }
        window?.title = title
        window?.subtitle = subtitle
    }
}
