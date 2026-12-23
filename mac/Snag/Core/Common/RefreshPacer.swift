import AppKit
import Combine

/// Turns a stream of changes into a few refreshes a second, and none while the main window cannot be seen.
@MainActor
final class RefreshPacer {

    static let trafficInterval: TimeInterval = 0.25

    private let interval: TimeInterval
    private let isOnScreen: @MainActor () -> Bool
    private let refresh: @MainActor () -> Void
    private var isScheduled = false
    private var isStale = false
    private var lastRefresh = Date.distantPast
    private var visibility: AnyCancellable?

    init(
        interval: TimeInterval = RefreshPacer.trafficInterval,
        isOnScreen: @escaping @MainActor () -> Bool = { RefreshPacer.isMainWindowOnScreen },
        refresh: @escaping @MainActor () -> Void
    ) {
        self.interval = interval
        self.isOnScreen = isOnScreen
        self.refresh = refresh
        visibility = NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isStale else { return }
                    self.request()
                }
            }
    }

    /// Refreshes once the current change is complete, and at most once per `interval`.
    func request() {
        guard !isScheduled else { return }
        guard isOnScreen() else {
            isStale = true
            return
        }
        isStale = false
        isScheduled = true
        let delay = max(0, interval - Date().timeIntervalSince(lastRefresh))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.isScheduled = false
            self.lastRefresh = Date()
            self.refresh()
        }
    }

    /// The occlusion state can be a second late, so the window of the active app counts as seen.
    private static var isMainWindowOnScreen: Bool {
        NSApp.windows.contains {
            $0.contentViewController is ViewController && $0.isVisible && (NSApp.isActive || $0.occlusionState.contains(.visible))
        }
    }
}

/// Redraws a view that shows counts of `devices`, at the pace of `RefreshPacer`.
@MainActor
final class DeviceUpdates: ObservableObject {

    private var changes: AnyCancellable?

    init(_ devices: [SnagDeviceController]) {
        let pacer = RefreshPacer { [weak self] in self?.objectWillChange.send() }
        changes = Publishers.MergeMany(devices.map(\.objectWillChange)).sink { _ in pacer.request() }
    }
}
