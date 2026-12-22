import Foundation
import ObjectiveC.runtime

/// Answers requests that match a mock rule. Other requests load as usual.
final class SnagMockURLProtocol: URLProtocol {

    nonisolated(unsafe) private static var ruleKey: UInt8 = 0

    // MARK: - Installing

    /// Adds this protocol to the shared session and to every session configuration made later. Call once.
    static func install() {
        URLProtocol.registerClass(SnagMockURLProtocol.self)
        for name in ["defaultSessionConfiguration", "ephemeralSessionConfiguration"] {
            addToConfigurations(from: NSSelectorFromString(name))
        }
    }

    private typealias ConfigurationGetter = @convention(c) (AnyObject, Selector) -> URLSessionConfiguration

    private static func addToConfigurations(from selector: Selector) {
        guard let method = class_getClassMethod(URLSessionConfiguration.self, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: ConfigurationGetter.self)
        let block: @convention(block) (AnyObject) -> URLSessionConfiguration = { owner in
            let configuration = original(owner, selector)
            let classes = configuration.protocolClasses ?? []
            if !classes.contains(where: { $0 == SnagMockURLProtocol.self }) {
                configuration.protocolClasses = [SnagMockURLProtocol.self] + classes
            }
            return configuration
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    // MARK: - URLProtocol

    private final class RuleBox: NSObject {
        let rule: SnagMockRule
        init(_ rule: SnagMockRule) { self.rule = rule }
    }

    /// Keeps the matched rule on the task, so a change to the rules cannot leave a claimed request without one.
    override class func canInit(with task: URLSessionTask) -> Bool {
        guard let request = task.currentRequest ?? task.originalRequest, let rule = matchingRule(for: request) else {
            return false
        }
        objc_setAssociatedObject(task, &ruleKey, RuleBox(rule), .OBJC_ASSOCIATION_RETAIN)
        return true
    }

    /// CFNetwork also asks by request, for its cache lookup, and the inherited method raises.
    override class func canInit(with request: URLRequest) -> Bool {
        matchingRule(for: request) != nil
    }

    private static func matchingRule(for request: URLRequest) -> SnagMockRule? {
        guard let url = request.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return SnagMockTable.shared.rule(method: request.httpMethod, url: url.absoluteString)
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private var rule: SnagMockRule?

    override func startLoading() {
        let claimed = task.flatMap { objc_getAssociatedObject($0, &Self.ruleKey) as? RuleBox }?.rule
        guard let rule = claimed ?? Self.matchingRule(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        self.rule = rule
        if let task { Snag.controller?.didMock(task, ruleId: rule.id) }
        // Runs on this thread's run loop, where the client expects its callbacks.
        perform(#selector(respond), with: nil, afterDelay: Double(rule.delayMs) / 1_000)
    }

    override func stopLoading() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
    }

    @objc private func respond() {
        guard let rule, let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: rule.statusCode, httpVersion: "HTTP/1.1", headerFields: rule.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if let task { Snag.controller?.didRespond(to: task, with: response, body: rule.body) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !rule.body.isEmpty { client?.urlProtocol(self, didLoad: rule.body) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
