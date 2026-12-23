import SwiftUI

enum APITest: String, CaseIterable, Identifiable {
    case getPost = "GET Post"
    case createPost = "POST Create"
    case putUpdate = "PUT Update"
    case patchPartial = "PATCH Partial"
    case delete = "DELETE"
    case getImage = "GET Image"
    case getLargeJSON = "GET Large JSON"
    case postLargeJSON = "POST Large JSON"
    case slowRequest = "Slow Request (Timeout Test)"
    case authBearer = "Auth Bearer"
    case authFail = "Auth Fail (401)"
    case status401 = "401 Unauthorized"
    case status403 = "403 Forbidden"
    case status404 = "404 Not Found"
    case status500 = "500 Internal Server Error"
    case status503 = "503 Service Unavailable"
    case multipartUpload = "Multipart Upload"
    case queryParams = "Query Params"
    case multipleRequests = "Multiple Requests Test"
    case fragilePost = "Fragile Post"

    var id: Self { self }

    var category: String {
        switch self {
        case .getPost, .createPost, .putUpdate, .patchPartial, .delete: "CRUD"
        case .getImage, .getLargeJSON, .postLargeJSON, .slowRequest: "Image & JSON"
        case .authBearer, .authFail, .status401, .status403, .status404, .status500, .status503: "Auth & Status"
        case .multipartUpload: "Upload"
        case .queryParams, .multipleRequests, .fragilePost: "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .getPost, .getImage, .getLargeJSON, .postLargeJSON, .queryParams: "arrow.down.circle"
        case .createPost, .multipartUpload: "arrow.up.circle"
        case .putUpdate, .patchPartial: "square.and.pencil"
        case .delete: "trash"
        case .authBearer, .authFail: "lock"
        case .slowRequest: "hourglass"
        case .status401, .status403: "exclamationmark.shield"
        case .status404: "questionmark"
        case .status500, .status503: "xmark.octagon"
        case .multipleRequests: "arrow.triangle.2.circlepath"
        case .fragilePost: "hammer"
        }
    }

    static var byCategory: [(category: String, tests: [APITest])] {
        Dictionary(grouping: allCases, by: \.category)
            .sorted { $0.key < $1.key }
            .map { (category: $0.key, tests: $0.value) }
    }
}

struct ContentView: View {
    @State private var responseText = "Tap a test to run"
    @State private var isLoading = false
    @State private var loadedImage: UIImage?

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "network")
                            .font(.system(size: 44))
                            .foregroundStyle(.blue)
                        Text("API Tester")
                            .font(.title2.bold())
                    }
                    .padding()

                    List {
                        ForEach(APITest.byCategory, id: \.category) { group in
                            Section(group.category) {
                                ForEach(group.tests) { test in
                                    Button {
                                        Task { await run(test) }
                                    } label: {
                                        Label(test.rawValue, systemImage: test.systemImage)
                                            .foregroundStyle(Color.primary)
                                            .padding(.vertical, 6)
                                    }
                                    .disabled(isLoading)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .frame(height: geometry.size.height * 0.5)

                    Divider()

                    ScrollView {
                        VStack(spacing: 16) {
                            if let loadedImage {
                                Image(uiImage: loadedImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 200)
                                    .clipShape(.rect(cornerRadius: 12))
                                    .padding(.horizontal)
                            }

                            ResponseView(responseText: responseText, isLoading: isLoading)
                                .padding(.horizontal)
                                .padding(.bottom)
                        }
                    }
                    .frame(height: geometry.size.height * 0.5)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .background(Color(.systemGroupedBackground))
        }
    }

    // MARK: - Test Runner

    private func run(_ test: APITest) async {
        isLoading = true
        responseText = "Loading..."
        loadedImage = nil

        switch test {
        case .getPost: await performJSONRequest("https://jsonplaceholder.typicode.com/posts/1", method: "GET")
        case .createPost: await performJSONRequest("https://jsonplaceholder.typicode.com/posts", method: "POST", body: ["title": "New Post", "body": "Hello", "userId": 1])
        case .putUpdate: await updatePost(method: "PUT")
        case .patchPartial: await updatePost(method: "PATCH")
        case .delete: await performJSONRequest("https://jsonplaceholder.typicode.com/posts/1", method: "DELETE")
        case .getImage: await loadImage()
        case .getLargeJSON: await performJSONRequest("https://raw.githubusercontent.com/miloyip/nativejson-benchmark/master/data/citm_catalog.json", method: "GET")
        case .postLargeJSON: await postLargeJSON()
        case .slowRequest: await performJSONRequest("https://httpbin.org/delay/8", method: "GET", timeout: 5)
        case .multipartUpload: await multipartUpload()
        case .authBearer: await authenticatedRequest(valid: true)
        case .authFail: await authenticatedRequest(valid: false)
        case .queryParams: await requestWithQueryParams()
        case .status401: await testHTTPStatus(401)
        case .status403: await testHTTPStatus(403)
        case .status404: await testHTTPStatus(404)
        case .status500: await testHTTPStatus(500)
        case .status503: await testHTTPStatus(503)
        case .multipleRequests: await multipleRequestsTest()
        case .fragilePost: await fragilePost()
        }

        isLoading = false
    }

    // MARK: - Network Helpers

    /// Trusts the response and crashes when a field it reads is not what it expects, to try Break My App on.
    private func fragilePost() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "https://jsonplaceholder.typicode.com/posts/2")!)
            let post = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            responseText = "\(post["title"] as! String), by user \(post["userId"] as! Int)"
        } catch {
            responseText = "Error: \(error.localizedDescription)"
        }
    }

    private func testHTTPStatus(_ statusCode: Int) async {
        await executeRequest(URLRequest(url: URL(string: "https://httpbin.org/status/\(statusCode)")!))
    }

    private func performJSONRequest(_ urlString: String, method: String, body: [String: Any]? = nil, timeout: TimeInterval? = nil) async {
        guard let url = URL(string: urlString) else {
            responseText = "Invalid URL: \(urlString)"
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Swift-Tester/1.0", forHTTPHeaderField: "User-Agent")
        if let timeout { request.timeoutInterval = timeout }
        if let body {
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            } catch {
                responseText = "JSON encoding error: \(error.localizedDescription)"
                return
            }
        }
        await executeRequest(request)
    }

    nonisolated private static func displayText(_ data: Data, limit: Int) -> String {
        guard let text = String(validating: data, as: UTF8.self) else { return "(binary data)" }
        return text.count > limit ? String(text.prefix(limit)) + "\n... (truncated)" : text
    }

    private func executeRequest(_ request: URLRequest) async {
        let method = request.httpMethod ?? "GET"
        let urlString = request.url?.absoluteString ?? ""
        let separator = String(repeating: "=", count: 60)

        print("\n\(separator)")
        print("🚀 [REQUEST] \(method) \(urlString)")
        if let headers = request.allHTTPHeaderFields, !headers.isEmpty {
            print("📋 [HEADERS]")
            headers.forEach { print("   \($0.key): \($0.value)") }
        }
        if let body = request.httpBody {
            print("📦 [BODY] \(Self.displayText(body, limit: 2000))")
        }
        print(String(repeating: "-", count: 60))

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                print("❌ [ERROR] Invalid response")
                responseText = "Invalid response"
                return
            }

            let status = "\(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode))"
            let headers = http.allHeaderFields.map { "\($0): \($1)" }.joined(separator: "\n")
            let body = Self.displayText(data, limit: 2000)

            print("✅ [RESPONSE] Status: \(status)")
            print("📋 [RESPONSE HEADERS]\n\(headers)")
            print("📦 [RESPONSE BODY]\n\(body)")
            print("\(separator)\n")

            responseText = """
            \(method) \(urlString)
            Status: \(status)

            Headers:
            \(headers)

            Body:
            \(body)
            """
        } catch let urlError as URLError where urlError.code == .timedOut {
            print("❌ [ERROR] Request timed out\n\(separator)\n")
            responseText = "Request timed out"
        } catch {
            print("❌ [ERROR] \(error.localizedDescription)\n\(separator)\n")
            responseText = "Request failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Individual Tests

    private func updatePost(method: String) async {
        await performJSONRequest("https://jsonplaceholder.typicode.com/posts/1", method: method, body: ["id": 1, "title": "Updated", "body": "Updated", "userId": 1])
    }

    private func postLargeJSON() async {
        var body: [String: Any] = [:]
        for i in 1...100 {
            body["item_\(i)"] = "This is a large piece of data for item \(i) to test large JSON request and response payloads."
            body["nested_\(i)"] = ["id": i, "value": Double.random(in: 0...1000), "active": true]
        }
        await performJSONRequest("https://httpbin.org/post", method: "POST", body: body)
    }

    private func loadImage() async {
        do {
            let (data, response) = try await URLSession.shared.data(from: URL(string: "https://picsum.photos/800/600")!)
            loadedImage = UIImage(data: data)
            let status = (response as? HTTPURLResponse)?.statusCode.description ?? "not HTTP"
            responseText = "GET Image\nStatus: \(status)\nSize: \(data.count) bytes"
        } catch {
            responseText = "Image load failed: \(error.localizedDescription)"
        }
    }

    private func multipartUpload() async {
        var request = URLRequest(url: URL(string: "https://httpbin.org/post")!)
        request.httpMethod = "POST"
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"title\"\r\n\r\nMy Vacation Photo\r\n".utf8))
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(Data("Fake image data".utf8))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        await executeRequest(request)
    }

    private func authenticatedRequest(valid: Bool) async {
        var request = URLRequest(url: URL(string: "https://httpbin.org/bearer")!)
        request.setValue("Bearer \(valid ? "valid-bearer" : "invalid")", forHTTPHeaderField: "Authorization")
        await executeRequest(request)
    }

    private func requestWithQueryParams() async {
        var url = URL(string: "https://httpbin.org/get")!
        url.append(queryItems: [
            URLQueryItem(name: "search", value: "swift network"),
            URLQueryItem(name: "page", value: "1")
        ])
        await performJSONRequest(url.absoluteString, method: "GET")
    }

    private func multipleRequestsTest() async {
        responseText = "Starting multiple requests...\n"

        let delays = [3, 1, 2]
        await withTaskGroup(of: String.self) { group in
            for (index, delay) in delays.enumerated() {
                group.addTask {
                    do {
                        let (data, response) = try await URLSession.shared.data(from: URL(string: "https://httpbin.org/delay/\(delay)")!)
                        let status = (response as? HTTPURLResponse)?.statusCode.description ?? "not HTTP"
                        return "Request \(index + 1) done. Status: \(status)\nBody:\n\(Self.displayText(data, limit: 500))\n"
                    } catch {
                        return "Request \(index + 1) failed: \(error.localizedDescription)\n"
                    }
                }
            }

            for await resultText in group {
                responseText += "\n\(resultText)"
            }
        }

        responseText += "\nAll requests finished."
    }
}

private struct ResponseView: View {
    let responseText: String
    let isLoading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Response").font(.headline)
                Spacer()
                if isLoading { ProgressView() }
            }
            ScrollView {
                Text(responseText)
                    .font(.system(.body, design: .monospaced))
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(.rect(cornerRadius: 10))
            }
        }
    }
}

#Preview {
    ContentView()
}
