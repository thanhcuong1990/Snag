import Foundation
import ObjectiveC.runtime

/// Answers requests that match a mock rule or that a test condition takes from the server. Others load as usual.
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
        if let plan = SnagSimulator.plan(of: task) { return plan.outcome != .server }
        guard let request = SnagTaskRequest.current(of: task), let rule = matchingRule(method: request.httpMethod, url: request.url) else {
            return false
        }
        objc_setAssociatedObject(task, &ruleKey, RuleBox(rule), .OBJC_ASSOCIATION_RETAIN)
        return true
    }

    /// CFNetwork also asks by request, for its cache lookup, and the inherited method raises.
    override class func canInit(with request: URLRequest) -> Bool {
        matchingRule(method: request.httpMethod, url: request.url) != nil
    }

    private static func matchingRule(method: String?, url: URL?) -> SnagMockRule? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return SnagMockTable.shared.rule(method: method, url: url.absoluteString)
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private var rule: SnagMockRule?

    override func startLoading() {
        if let task, let plan = SnagSimulator.plan(of: task) {
            follow(plan)
            return
        }
        let claimed = task.flatMap { objc_getAssociatedObject($0, &Self.ruleKey) as? RuleBox }?.rule
        guard let rule = claimed ?? Self.matchingRule(method: request.httpMethod, url: request.url) else {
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

    /// The task waited for the plan's delay before it started.
    private func follow(_ plan: SnagPlan) {
        switch plan.outcome {
        case .server, .lost: client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .timedOut: client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case .notRecorded:
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable, userInfo: [
                NSLocalizedDescriptionKey: "The session Snag replays has no answer to this request",
            ]))
        case .status(let code):
            var headers = ["Content-Type": "application/json"]
            if code == 429 || code == 503 { headers["Retry-After"] = "5" }
            answer(status: code, headers: headers, body: Data(#"{"error":"Simulated by Snag"}"#.utf8))
        case .recorded(let entry):
            answer(status: entry.statusCode, headers: entry.headers, body: entry.body)
        }
    }

    @objc private func respond() {
        guard let rule else { return }
        answer(status: rule.statusCode, headers: rule.headers, body: rule.body)
    }

    private func answer(status: Int, headers: [String: String], body: Data) {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if let task { Snag.controller?.didRespond(to: task, with: response, body: body) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
