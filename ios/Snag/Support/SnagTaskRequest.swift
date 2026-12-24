import Foundation
import ObjectiveC.runtime
import os

/// The request of a task, copied once before the task first starts.
/// Swift copies a task's request on every read, which crashes when URLSession changes a running task's request at the same time.
enum SnagTaskRequest {

    private final class Box: NSObject {
        let request: URLRequest?
        init(_ request: URLRequest?) { self.request = request }
    }

    nonisolated(unsafe) private static var key: UInt8 = 0
    private static let lock = OSAllocatedUnfairLock()

    /// Call before the task starts. Later calls for the same task do nothing.
    static func capture(_ task: URLSessionTask) {
        lock.withLock {
            guard objc_getAssociatedObject(task, &key) == nil else { return }
            objc_setAssociatedObject(task, &key, Box(task.currentRequest ?? task.originalRequest), .OBJC_ASSOCIATION_RETAIN)
        }
    }

    /// Nil when the task started before Snag did. Callable from any thread.
    static func captured(from task: URLSessionTask) -> URLRequest? {
        (objc_getAssociatedObject(task, &key) as? Box)?.request
    }

    /// The request the task sends now, which a redirect replaces. Read only its URL and method, and never cast it to `URLRequest`: the cast copies it.
    static func current(of task: URLSessionTask) -> NSURLRequest? {
        task.value(forKey: "currentRequest") as? NSURLRequest
    }

    /// The request the app made. The limits of `current(of:)` apply.
    static func original(of task: URLSessionTask) -> NSURLRequest? {
        task.value(forKey: "originalRequest") as? NSURLRequest
    }
}
