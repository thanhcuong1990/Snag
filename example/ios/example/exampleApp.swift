import SwiftUI
import OSLog
import Snag

@main
struct ExampleApp: App {
    private struct SampleLog: Encodable {
        struct User: Encodable {
            let name: String
            let email: String
            let age: Int
        }
        let user: User
        let items: [String]
        let isActive: Bool
        let balance: Double
    }

    private let benchmark = Benchmark(environment: ProcessInfo.processInfo.environment)

    init() {
        guard benchmark == nil else { return }
        print("Snag Example: Standard print log")
        NSLog("Snag Example: NSLog message")
        Snag.log("Snag Example: Manual Snag.log call")

        let logger = Logger(subsystem: "com.snag.example", category: "Lifecycle")
        logger.info("Snag Example: Logger info message")
        logger.warning("Snag Example: Logger warning message")
        logger.error("Snag Example: Logger error message")

        let sample = SampleLog(
            user: .init(name: "John Doe", email: "john@example.com", age: 30),
            items: ["apple", "banana", "cherry"],
            isActive: true,
            balance: 123.45
        )
        do {
            let json = try JSONEncoder().encode(sample)
            Snag.log(String(decoding: json, as: UTF8.self), level: "info", tag: "JSON Test")
        } catch {
            logger.error("Snag Example: could not encode the sample JSON log: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            if let benchmark {
                Text("Benchmark running").task { await benchmark.run() }
            } else {
                ContentView()
            }
        }
    }
}
