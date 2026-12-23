import Foundation
import Snag

/// Measures what this app spends on a steady flow of requests. Started by `scripts/sdk-benchmark`.
nonisolated struct Benchmark: Sendable {
    nonisolated struct Result: Encodable {
        var idleBefore = 0.0
        var idleAfter = 0.0
        var cpuPerRequest = 0.0
        var latency = 0.0
        var memory = 0.0
        var peakMemory = 0.0
        var failed = 0
        var queued = 0
        var dropped = 0
        var firstStreamedPiece = 0.0
    }

    private struct EmptyStream: Error {}

    private let server: String
    private let output: URL
    private let requests: Int
    private let size: Int
    private let rate: Double

    /// Returns nil when the script did not launch the app.
    init?(environment: [String: String]) {
        guard let server = environment["SNAG_BENCH_SERVER"] else { return nil }
        guard let output = environment["SNAG_BENCH_OUTPUT"],
              let requests = environment["SNAG_BENCH_REQUESTS"].flatMap(Int.init),
              let size = environment["SNAG_BENCH_SIZE"].flatMap(Int.init),
              let rate = environment["SNAG_BENCH_RATE"].flatMap(Double.init) else {
            preconditionFailure("SNAG_BENCH_SERVER needs OUTPUT, REQUESTS, SIZE and RATE as well")
        }
        self.server = server
        self.output = URL(fileURLWithPath: output)
        self.requests = requests
        self.size = size
        self.rate = rate
    }

    func run() async {
        do {
            var result = Result()
            try await Task.sleep(for: .seconds(4))
            result.idleBefore = try await idleCPU()

            let cpu = Self.cpuTime()
            let latencies = await sendRequests()
            try await Task.sleep(for: .seconds(2))
            result.cpuPerRequest = (Self.cpuTime() - cpu) * 1000 / Double(requests)
            result.failed = requests - latencies.count
            result.latency = latencies.reduce(0, +) * 1000 / Double(max(1, latencies.count))
            (result.memory, result.peakMemory) = Self.memory()
            let queue = Snag.metrics().preAuthQueue
            (result.queued, result.dropped) = (queue.queuedPackets, queue.droppedPackets)

            result.idleAfter = try await idleCPU()
            result.firstStreamedPiece = try await firstStreamedPiece()
            try JSONEncoder().encode(result).write(to: output, options: .atomic)
        } catch {
            fatalError("Benchmark failed: \(error)")
        }
    }

    private func sendRequests() async -> [Double] {
        let start = Date()
        return await withTaskGroup(of: Double?.self) { group in
            for index in 0..<requests {
                let wait = start.addingTimeInterval(Double(index) / rate).timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                group.addTask {
                    let sent = Date()
                    let request = URLRequest(url: url("/json/\(size)?i=\(index)"), cachePolicy: .reloadIgnoringLocalCacheData)
                    guard (try? await URLSession.shared.data(for: request)) != nil else { return nil }
                    return Date().timeIntervalSince(sent)
                }
            }
            return await group.reduce(into: []) { if let latency = $1 { $0.append(latency) } }
        }
    }

    /// Milliseconds until the app holds the first piece of a stream that lasts three seconds.
    private func firstStreamedPiece() async throws -> Double {
        let sent = Date()
        let (bytes, _) = try await URLSession.shared.bytes(from: url("/stream"))
        for try await _ in bytes.lines { return Date().timeIntervalSince(sent) * 1000 }
        throw EmptyStream()
    }

    private func url(_ path: String) -> URL {
        guard let url = URL(string: server + path) else { preconditionFailure("Invalid server \(server)") }
        return url
    }

    /// Percent of one core over six quiet seconds.
    private func idleCPU() async throws -> Double {
        let before = Self.cpuTime()
        try await Task.sleep(for: .seconds(6))
        return (Self.cpuTime() - before) / 6 * 100
    }

    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    /// The memory the system counts for this app, now and at its highest, in MB.
    private static func memory() -> (now: Double, peak: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        precondition(status == KERN_SUCCESS, "task_info failed: \(status)")
        return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
    }
}
