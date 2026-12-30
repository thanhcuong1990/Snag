import Foundation

/// The phases URLSession measured for a task.
enum SnagTaskTiming {

    /// URLSession hands its metrics only to a delegate that asks for them, and most requests have none.
    private static let metricsSelector = NSSelectorFromString("_incompleteTaskMetrics")
    /// A shorter wait is only the time between two of URLSession's own steps.
    private static let shortestWait: TimeInterval = 0.001

    /// Call on the thread that ends the task, where URLSession no longer changes its metrics.
    /// Nil when nothing was measured, such as for a response from a `URLProtocol`.
    static func read(from task: URLSessionTask, until end: Date) -> [SnagRequestTiming]? {
        guard task.responds(to: metricsSelector),
              let metrics = task.perform(metricsSelector)?.takeUnretainedValue() as? URLSessionTaskMetrics else { return nil }
        let all = metrics.transactionMetrics
        // URLSession looks into its cache before a request, and only the last look can have found something.
        let sent = all.enumerated().filter { index, transaction in
            transaction.resourceFetchType == .networkLoad
                || (transaction.resourceFetchType == .localCache && index == all.count - 1)
        }.map(\.element)
        let timings = sent.enumerated().compactMap { index, transaction in
            timing(of: transaction, end: index == sent.count - 1 ? end : transaction.responseStartDate, showsURL: sent.count > 1)
        }
        return timings.isEmpty ? nil : timings
    }

    /// `end` closes the phase that was going on when the request failed.
    private static func timing(of transaction: URLSessionTaskTransactionMetrics, end: Date?, showsURL: Bool) -> SnagRequestTiming? {
        // Swift's `request` copies the whole request.
        let url = showsURL ? (transaction.value(forKey: "request") as? NSURLRequest)?.url.flatMap(withoutSecrets) : nil
        if transaction.resourceFetchType == .localCache {
            return SnagRequestTiming(url: url, fromCache: true, phases: [])
        }
        var phases: [SnagRequestTiming.Phase] = []
        func add(_ name: String, from start: Date?, to next: Date?) {
            guard let start, let next = next ?? end, next >= start else { return }
            phases.append(.init(name: name, start: start, end: next))
        }
        let first = transaction.domainLookupStartDate ?? transaction.connectStartDate ?? transaction.requestStartDate
        if let fetch = transaction.fetchStartDate, let first, first.timeIntervalSince(fetch) >= shortestWait {
            add("queued", from: fetch, to: first)
        }
        add("dns", from: transaction.domainLookupStartDate, to: transaction.domainLookupEndDate)
        add("connect", from: transaction.connectStartDate, to: transaction.secureConnectionStartDate ?? transaction.connectEndDate)
        add("tls", from: transaction.secureConnectionStartDate, to: transaction.secureConnectionEndDate ?? transaction.connectEndDate)
        add("request", from: transaction.requestStartDate, to: transaction.requestEndDate)
        add("waiting", from: transaction.requestEndDate, to: transaction.responseStartDate)
        add("download", from: transaction.responseStartDate, to: transaction.responseEndDate)
        // The times of a connection are whole milliseconds, so it can seem to end after the request began.
        for index in phases.indices.dropLast().reversed() {
            let next = phases[index + 1].start
            phases[index].start = min(phases[index].start, next)
            phases[index].end = min(phases[index].end, next)
        }
        guard !phases.isEmpty else { return nil }
        return SnagRequestTiming(url: url, reusedConnection: transaction.isReusedConnection ? true : nil, phases: phases)
    }

    private static func withoutSecrets(_ url: URL) -> String? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        parts?.user = nil
        parts?.password = nil
        parts?.query = nil
        parts?.fragment = nil
        return parts?.string
    }
}
