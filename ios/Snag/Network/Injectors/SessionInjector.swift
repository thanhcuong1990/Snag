import Foundation
import ObjectiveC.runtime

/// Called on whatever thread URLSession uses for the task.
protocol SnagSessionInjectorDelegate: AnyObject, Sendable {
    func sessionInjector(_ injector: SnagSessionInjector, didStart dataTask: URLSessionTask)
    /// When a task the app resumed may start.
    func sessionInjector(_ injector: SnagSessionInjector, startOf task: URLSessionTask) -> SnagSimulator.Start
    func sessionInjector(_ injector: SnagSessionInjector, didReceiveResponse dataTask: URLSessionTask, response: URLResponse)
    func sessionInjector(_ injector: SnagSessionInjector, didReceiveData dataTask: URLSessionTask, data: Data)
    func sessionInjector(_ injector: SnagSessionInjector, didFinish dataTask: URLSessionTask, error: String?)
}

final class SnagSessionInjector: NSObject, Sendable {

    private weak let delegate: (any SnagSessionInjectorDelegate)?
    private let handledConnectionKey = "com.snag.handledConnection.\(UUID().uuidString)"

    init(delegate: any SnagSessionInjectorDelegate) {
        self.delegate = delegate
        super.init()
    }

    /// Swizzles URLSession internals. Call once.
    func install() {
        var sessionClass: AnyClass? = NSClassFromString("__NSCFURLLocalSessionConnection")
        let privateTaskClass: AnyClass? = NSClassFromString("__NSCFURLSessionTask")
        
        if sessionClass == nil {
            sessionClass = NSClassFromString("__NSCFURLSessionConnection")
        }
        
        if let sessionClass = sessionClass {
            swizzleSessionDidReceiveData(sessionClass)
            swizzleSessionDidReceiveResponse(sessionClass)
            swizzleSessionDidFinishWithError(sessionClass)
        }
        
        if let backgroundTaskClass = Self.backgroundTaskClass {
            swizzleBackgroundTaskDidFinishWithError(backgroundTaskClass)
        }

        swizzleSessionTaskResume(URLSessionTask.self)
        
        if let privateTaskClass = privateTaskClass {
            swizzleSessionTaskResume(privateTaskClass)
        }
    }
    
    typealias ResumeBlock = @convention(c) @Sendable (AnyObject, Selector) -> Void
    typealias DidReceiveResponseBlock = @convention(c) (AnyObject, Selector, AnyObject, Bool) -> Void
    typealias DidReceiveResponseRewriteBlock = @convention(c) (AnyObject, Selector, AnyObject, Bool, Bool) -> Void
    typealias DidReceiveDataBlock = @convention(c) (AnyObject, Selector, AnyObject) -> Void
    typealias DidFinishWithErrorBlock = @convention(c) (AnyObject, Selector, AnyObject?) -> Void

    /// The system runs these tasks in another process, outside the connection class and any `URLProtocol`.
    private static let backgroundTaskClass: AnyClass? = NSClassFromString("__NSCFBackgroundSessionTask")

    static func isInBackgroundSession(_ task: URLSessionTask) -> Bool {
        backgroundTaskClass.map { task.isKind(of: $0) } ?? false
    }

    /// AVFoundation's download tasks raise an exception when their request or response is read.
    private static func hidesRequest(_ task: URLSessionTask) -> Bool {
        ["AVAssetDownloadTask", "AVAggregateAssetDownloadTask"].contains { name in
            NSClassFromString(name).map { task.isKind(of: $0) } ?? false
        }
    }

    private func swizzleSessionTaskResume(_ cls: AnyClass) {
        let selector = NSSelectorFromString("resume")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        
        let originalImp = method_getImplementation(method)
        let original = unsafeBitCast(originalImp, to: ResumeBlock.self)
        
        let block: @convention(block) (AnyObject) -> Void = { [weak self] (instance) in
            if let self, let delegate = self.delegate, let task = instance as? URLSessionTask, !Self.hidesRequest(task) {
                SnagTaskRequest.capture(task)
                var delay = 0
                switch delegate.sessionInjector(self, startOf: task) {
                case .now:
                    delegate.sessionInjector(self, didStart: task)
                case .after(let milliseconds):
                    delegate.sessionInjector(self, didStart: task)
                    delay = milliseconds
                case .waiting(let milliseconds):
                    delay = milliseconds
                }
                if delay > 0 {
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) {
                        original(task, NSSelectorFromString("resume"))
                    }
                    return
                }
            }
            
            original(instance, selector)
        }
        
        let newImp = imp_implementationWithBlock(block)
        method_setImplementation(method, newImp)
    }
    
    /// Runs URLSession's own handling of an event.
    /// When a response's type has to be guessed, URLSession holds its first bytes back and then reports the response and those bytes again from inside that handling.
    private func handle(_ connection: AnyObject, _ original: () -> Void) {
        let thread = Thread.current.threadDictionary
        let previous = thread[handledConnectionKey]
        thread[handledConnectionKey] = ObjectIdentifier(connection)
        original()
        thread[handledConnectionKey] = previous
    }

    private func isRepeat(_ connection: AnyObject) -> Bool {
        Thread.current.threadDictionary[handledConnectionKey] as? ObjectIdentifier == ObjectIdentifier(connection)
    }

    private func reportResponse(_ response: AnyObject, on connection: AnyObject) {
        guard !isRepeat(connection), let task = connection.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task),
              let response = response as? URLResponse else { return }
        delegate?.sessionInjector(self, didReceiveResponse: task, response: response)
    }

    /// The method's name depends on the version of the system.
    private func swizzleSessionDidReceiveResponse(_ cls: AnyClass) {
        let rewriteSelector = NSSelectorFromString("_didReceiveResponse:sniff:rewrite:")
        if let method = class_getInstanceMethod(cls, rewriteSelector) {
            let original = unsafeBitCast(method_getImplementation(method), to: DidReceiveResponseRewriteBlock.self)
            let block: @convention(block) (AnyObject, AnyObject, Bool, Bool) -> Void = { [weak self] (instance, response, sniff, rewrite) in
                self?.reportResponse(response, on: instance)
                original(instance, rewriteSelector, response, sniff, rewrite)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
            return
        }

        let selector = NSSelectorFromString("_didReceiveResponse:sniff:")
        if let method = class_getInstanceMethod(cls, selector) {
            let original = unsafeBitCast(method_getImplementation(method), to: DidReceiveResponseBlock.self)
            let block: @convention(block) (AnyObject, AnyObject, Bool) -> Void = { [weak self] (instance, response, sniff) in
                self?.reportResponse(response, on: instance)
                original(instance, selector, response, sniff)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }
    
    private func swizzleSessionDidReceiveData(_ cls: AnyClass) {
        let selector = NSSelectorFromString("_didReceiveData:")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        
        let originalImp = method_getImplementation(method)
        let original = unsafeBitCast(originalImp, to: DidReceiveDataBlock.self)
        
        let block: @convention(block) (AnyObject, AnyObject) -> Void = { [weak self] (instance, dataObj) in
            guard let self else { return original(instance, selector, dataObj) }
            if !self.isRepeat(instance),
               let task = instance.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task),
               let data = dataObj as? Data {
                self.delegate?.sessionInjector(self, didReceiveData: task, data: data)
            }
            
            self.handle(instance) { original(instance, selector, dataObj) }
        }
        
        let newImp = imp_implementationWithBlock(block)
        method_setImplementation(method, newImp)
    }
    
    private func swizzleSessionDidFinishWithError(_ cls: AnyClass) {
        let selector = NSSelectorFromString("_didFinishWithError:")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        
        let originalImp = method_getImplementation(method)
        let original = unsafeBitCast(originalImp, to: DidFinishWithErrorBlock.self)
        
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { [weak self] (instance, errorObj) in
            guard let self else { return original(instance, selector, errorObj) }
            if let task = instance.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task) {
                self.delegate?.sessionInjector(self, didFinish: task, error: errorObj.map(SnagRequestError.describe))
            }
            
            self.handle(instance) { original(instance, selector, errorObj) }
        }
        
        let newImp = imp_implementationWithBlock(block)
        method_setImplementation(method, newImp)
    }

    private func swizzleBackgroundTaskDidFinishWithError(_ cls: AnyClass) {
        let selector = NSSelectorFromString("_onqueue_didFinishWithError:")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: DidFinishWithErrorBlock.self)

        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { [weak self] (instance, errorObj) in
            if let self, let task = instance as? URLSessionTask, !Self.hidesRequest(task) {
                self.delegate?.sessionInjector(self, didFinish: task, error: errorObj.map(SnagRequestError.describe))
            }
            original(instance, selector, errorObj)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
