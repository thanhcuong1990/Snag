import Foundation

class SnagCarrier {
    let id: String

    weak var urlSessionTask: URLSessionTask?

    var response: URLResponse?

    var startDate: Date?
    var endDate: Date?

    var data: Data?
    var error: String?
    var mockId: String?
    var simulated: String?
    var caller: [String]?
    var timing: [SnagRequestTiming]?

    var isCompleted: Bool = false
    var hasSentInitialPacket: Bool = false
    var shouldSkipBody: Bool = false

    let maxBodyBytes: Int
    var responseBodyTruncated: Bool = false

    var capturedURL: URL?
    var capturedRequestMethod: String?
    var capturedRequestHeaders: [String: String]?
    var capturedRequestBody: Data?
    var capturedRequestBodyTruncated: Bool = false

    init(task: URLSessionTask, maxBodyBytes: Int) {
        self.maxBodyBytes = maxBodyBytes
        self.id = SnagUtility.uuid()
        self.urlSessionTask = task
        self.setup()
        self.captureRequest(from: SnagTaskRequest.captured(from: task))
        self.followRedirect()
    }

    var didCaptureRequest: Bool {
        return self.capturedURL != nil || self.capturedRequestMethod != nil
    }

    /// Takes the URL and method of the request the task sends now.
    func followRedirect() {
        guard let task = self.urlSessionTask, let request = SnagTaskRequest.current(of: task) else { return }
        if let url = request.url { self.capturedURL = url }
        if let method = request.httpMethod { self.capturedRequestMethod = method }
    }

    private func captureRequest(from request: URLRequest?) {
        guard let request = request else { return }
        self.capturedURL = request.url
        self.capturedRequestMethod = request.httpMethod
        self.capturedRequestHeaders = request.allHTTPHeaderFields
        let (cappedBody, wasTruncated) = cappedRequestBody(request.httpBody)
        self.capturedRequestBody = cappedBody
        self.capturedRequestBodyTruncated = wasTruncated
    }

    private func setup() {
        self.startDate = Date()
        self.data = nil
        self.isCompleted = false
    }

    func append(data: Data) {
        if self.shouldSkipBody { return }
        if self.responseBodyTruncated { return }

        let currentCount = self.data?.count ?? 0
        let remaining = self.maxBodyBytes - currentCount
        if remaining <= 0 {
            self.responseBodyTruncated = true
            return
        }

        if data.count <= remaining {
            if self.data == nil {
                var initial = Data()
                initial.reserveCapacity(self.expectedCapacity(currentlyAccumulated: 0, incoming: data.count))
                initial.append(data)
                self.data = initial
            } else {
                self.data?.append(data)
            }
        } else {
            if self.data == nil {
                var initial = Data()
                initial.reserveCapacity(remaining)
                initial.append(data.prefix(remaining))
                self.data = initial
            } else {
                self.data?.append(data.prefix(remaining))
            }
            self.responseBodyTruncated = true
        }
    }

    private func expectedCapacity(currentlyAccumulated: Int, incoming: Int) -> Int {
        if let length = expectedContentLength(), length > 0 {
            return min(length, self.maxBodyBytes)
        }
        return min(currentlyAccumulated + incoming, self.maxBodyBytes)
    }

    private func expectedContentLength() -> Int? {
        if let response = self.response as? HTTPURLResponse {
            return Int(response.expectedContentLength)
        }
        if let task = self.urlSessionTask, let response = task.response as? HTTPURLResponse {
            return Int(response.expectedContentLength)
        }
        return nil
    }

    func complete(at date: Date) {
        self.endDate = date
        self.isCompleted = true
    }

    func packet() -> SnagPacket {
        var packet = SnagPacket()
        packet.id = self.id

        var httpResponse: HTTPURLResponse?

        if let response = self.response as? HTTPURLResponse {
            httpResponse = response
        } else if let task = self.urlSessionTask, let response = task.response as? HTTPURLResponse {
            httpResponse = response
            self.response = response
            // The task may have followed a redirect since the request was read.
            self.followRedirect()
        }

        var requestInfo = SnagRequestInfo()

        requestInfo.url = self.capturedURL
        requestInfo.requestHeaders = self.capturedRequestHeaders
        requestInfo.requestBody = self.capturedRequestBody
        requestInfo.requestMethod = self.capturedRequestMethod
        if self.capturedRequestBodyTruncated { requestInfo.requestBodyTruncated = true }

        if let httpResponse = httpResponse {
            requestInfo.responseHeaders = httpResponse.allHeaderFields as? [String: String]
            requestInfo.statusCode = String(httpResponse.statusCode)
        } else if self.error != nil {
            requestInfo.statusCode = "ERR"
        } else {
            requestInfo.statusCode = "---"
        }

        if self.isCompleted && !self.shouldSkipBody {
            requestInfo.responseData = self.data
            if self.responseBodyTruncated { requestInfo.responseBodyTruncated = true }
        }

        if self.shouldSkipBody {
            requestInfo.requestBody = nil
            requestInfo.responseData = nil
            requestInfo.requestBodyTruncated = nil
            requestInfo.responseBodyTruncated = nil
        }

        requestInfo.mockId = self.mockId
        requestInfo.simulated = self.simulated
        requestInfo.error = self.error
        requestInfo.caller = self.caller
        requestInfo.timing = self.timing
        requestInfo.startDate = self.startDate
        requestInfo.endDate = self.endDate

        packet.requestInfo = requestInfo

        return packet
    }

    private func cappedRequestBody(_ body: Data?) -> (Data?, Bool) {
        guard let body = body else { return (nil, false) }
        if body.count <= self.maxBodyBytes { return (body, false) }
        return (body.prefix(self.maxBodyBytes), true)
    }
}
