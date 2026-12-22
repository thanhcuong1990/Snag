import AppKit
import SwiftUI

/// Holds the request picked with Select for Compare and shows two requests in one reused window.
@MainActor
final class ComparisonController: ObservableObject {

    static let shared = ComparisonController()

    @Published var base: SnagPacket?
    @Published private(set) var pair: (a: SnagPacket, b: SnagPacket)?

    private var window: NSWindow?

    private init() {}

    func compare(_ a: SnagPacket, _ b: SnagPacket) {
        pair = (a, b)
        base = nil
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func swap() {
        guard let pair else { return }
        self.pair = (pair.b, pair.a)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: ComparisonWindowView()))
        window.title = "Compare Requests".localized
        window.setContentSize(NSSize(width: 920, height: 640))
        window.contentMinSize = NSSize(width: 620, height: 360)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("CompareWindow")
        return window
    }
}

extension SnagPacket {

    /// Method and path, short enough for a menu item.
    var shortTitle: String {
        let path = requestInfo?.url.flatMap { URLComponents(string: $0)?.path } ?? ""
        let shown = path.count > 40 ? "…" + path.suffix(39) : path
        return [requestInfo?.requestMethod?.rawValue, shown.isEmpty ? "/" : shown].compactMap { $0 }.joined(separator: " ")
    }

    @MainActor func comparisonSide(rules: SecretRules?, now: Date) -> RequestComparison.Side {
        let info = requestInfo
        let url = info?.url ?? "(no URL)"
        let status: String = if hasTimedOut(now: now) {
            "timeout"
        } else if info?.isAwaitingResponse == true {
            "pending"
        } else {
            info?.statusCode ?? "unknown"
        }
        var duration: Int?
        if let start = info?.startDate, let end = info?.endDate {
            duration = Int((end.timeIntervalSince(start) * 1_000).rounded())
        }
        let source = [project?.projectName, device?.deviceName].compactMap { $0 }.joined(separator: " on ")
        return RequestComparison.Side(
            id: id, method: info?.requestMethod?.rawValue ?? "REQUEST",
            url: rules.map { SecretMasking.maskURL(url, rules: $0) } ?? url,
            status: status, durationMs: duration, source: source.isEmpty ? nil : source)
    }
}
