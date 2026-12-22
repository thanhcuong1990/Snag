import Combine
import Foundation

/// Holds a `wait` query until a matching request has its response.
@MainActor
final class RequestWaiter {

    private let request: QueryRequest
    /// Requests that already had their response, which a wait without `since` does not count.
    private let finishedBefore: Set<String>
    private var subscriptions: Set<AnyCancellable> = []

    /// `changed` is signaled whenever a request arrives or gets its response.
    init(for request: QueryRequest, changed: DispatchSemaphore) {
        self.request = request
        finishedBefore = request.since == nil
            ? QueryEngine(snapshot: QuerySnapshotBuilder.capture(for: request)).finishedIds() : []
        let controller = SnagController.shared
        controller.packetReceivedPublisher.merge(with: controller.packetUpdatedPublisher)
            .sink { packet in if packet.requestInfo != nil { changed.signal() } }
            .store(in: &subscriptions)
    }

    /// The id of the newest match that has its response.
    func match() -> String? {
        QueryEngine(snapshot: QuerySnapshotBuilder.capture(for: request)).finished(matching: request, except: finishedBefore)
    }

    func stop() {
        subscriptions.removeAll()
    }

    func timeoutError(seconds: Int) -> QueryError {
        var message = "No matching request got a response within \(seconds) seconds."
        let pending = QueryEngine(snapshot: QuerySnapshotBuilder.capture(for: request)).pending(matching: request)
        if !pending.isEmpty {
            message += " Still waiting for a response: \(pending.suffix(5).joined(separator: ", "))."
        }
        if SnagController.shared.connectedClients.isEmpty {
            message += " No app is connected to Snag, so open the app first."
        }
        return .timeout(message)
    }
}
