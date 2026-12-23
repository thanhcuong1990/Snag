import Foundation

/// The part of an app's requests that is one run of a flow. Times are when Snag received a request,
/// because the clocks of two devices can differ.
struct RunRange: Equatable, Hashable, Sendable {

    var start: Date?
    var end: Date?

    static let all = RunRange()
    /// A longer silence than this starts a new run.
    static let pause: TimeInterval = 60

    func contains(_ time: Date) -> Bool {
        if let start, time < start { return false }
        if let end, time > end { return false }
        return true
    }

    /// The runs in `times`, newest first. The newest has no end, so it takes in what arrives next.
    static func runs(in times: [Date]) -> [RunRange] {
        var runs: [RunRange] = []
        var last: Date?
        for time in times.sorted() {
            if let last, time.timeIntervalSince(last) <= pause {
                runs[runs.count - 1].end = time
            } else {
                runs.append(RunRange(start: time, end: time))
            }
            last = time
        }
        if !runs.isEmpty { runs[runs.count - 1].end = nil }
        return runs.reversed()
    }
}

/// Which requests of a run are compared.
struct RunFilter: Equatable, Sendable {

    /// Text the URL contains.
    var url: String?
    /// Leaves out images, video, scripts, styles and fonts.
    var apiOnly = true

    func includes(_ info: SnagRequestInfo) -> Bool {
        // Snag sent a resent request, not the app.
        guard info.resentFrom == nil else { return false }
        if let url, !url.isEmpty, !(info.url ?? "").localizedCaseInsensitiveContains(url) { return false }
        guard apiOnly else { return true }
        let path = (info.url ?? "").prefix { $0 != "?" && $0 != "#" }
        return RequestKind(contentType: info.responseContentType, url: info.url) == .api && !RequestKind.isMedia(path: path)
    }
}
