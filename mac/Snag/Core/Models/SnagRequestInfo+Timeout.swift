import Foundation

extension SnagRequestInfo {

    /// How long a request may wait for its response before Snag shows it as timed out.
    nonisolated static let responseTimeout: TimeInterval = 60

    /// The device has sent neither a status nor an end time.
    nonisolated var isAwaitingResponse: Bool {
        let code = statusCode ?? ""
        return (code.isEmpty || code == "---") && endDate == nil
    }

    /// Still awaiting a response `responseTimeout` after `start`.
    nonisolated func hasTimedOut(startedAt start: Date, now: Date) -> Bool {
        isAwaitingResponse && now.timeIntervalSince(start) >= Self.responseTimeout
    }
}

extension SnagPacket {

    /// When the device started the request, or when Snag received it if the device sent no start time.
    var startedAt: Date { requestInfo?.startDate ?? discoveryDate }

    func hasTimedOut(now: Date) -> Bool {
        requestInfo?.hasTimedOut(startedAt: startedAt, now: now) ?? false
    }
}
