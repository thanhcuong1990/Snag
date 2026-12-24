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
                let start = delegate.sessionInjector(self, startOf: task)
                if start == .waiting { return }
                delegate.sessionInjector(self, didStart: task)
                if case .after(let milliseconds) = start {
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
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
    
    private func swizzleSessionDidReceiveResponse(_ cls: AnyClass) {
         if #available(iOS 13.0, *) {
             let selector = NSSelectorFromString("_didReceiveResponse:sniff:rewrite:")
             guard let method = class_getInstanceMethod(cls, selector) else { return }
             
             let originalImp = method_getImplementation(method)
             let original = unsafeBitCast(originalImp, to: DidReceiveResponseRewriteBlock.self)
             
             let block: @convention(block) (AnyObject, AnyObject, Bool, Bool) -> Void = { [weak self] (instance, response, sniff, rewrite) in
                 if let self = self,
                    let task = instance.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task),
                    let urlResponse = response as? URLResponse {
                     self.delegate?.sessionInjector(self, didReceiveResponse: task, response: urlResponse)
                 }
                 
                 original(instance, selector, response, sniff, rewrite)
             }
             
             let newImp = imp_implementationWithBlock(block)
             method_setImplementation(method, newImp)
             return
         }
        
        let selector = NSSelectorFromString("_didReceiveResponse:sniff:")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        
        let originalImp = method_getImplementation(method)
        let original = unsafeBitCast(originalImp, to: DidReceiveResponseBlock.self)
        
        let block: @convention(block) (AnyObject, AnyObject, Bool) -> Void = { [weak self] (instance, response, sniff) in
            if let self = self,
               let task = instance.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task),
               let urlResponse = response as? URLResponse {
                self.delegate?.sessionInjector(self, didReceiveResponse: task, response: urlResponse)
            }
            
            original(instance, selector, response, sniff)
        }
        
        let newImp = imp_implementationWithBlock(block)
        method_setImplementation(method, newImp)
    }
    
    private func swizzleSessionDidReceiveData(_ cls: AnyClass) {
        let selector = NSSelectorFromString("_didReceiveData:")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        
        let originalImp = method_getImplementation(method)
        let original = unsafeBitCast(originalImp, to: DidReceiveDataBlock.self)
        
        let block: @convention(block) (AnyObject, AnyObject) -> Void = { [weak self] (instance, dataObj) in
            if let self = self,
               let task = instance.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task),
               let data = dataObj as? Data {
                self.delegate?.sessionInjector(self, didReceiveData: task, data: data)
            }
            
            original(instance, selector, dataObj)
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
            if let self = self,
               let task = instance.value(forKey: "task") as? URLSessionTask, !Self.hidesRequest(task) {
                self.delegate?.sessionInjector(self, didFinish: task, error: errorObj.map(SnagRequestError.describe))
            }
            
            original(instance, selector, errorObj)
        }
        
        let newImp = imp_implementationWithBlock(block)
        method_setImplementation(method, newImp)
    }
}
