@preconcurrency import Darwin
import Foundation
import OSLog

@available(iOS 15.0, *)
actor SnagLogInterceptor {

    static let shared = SnagLogInterceptor()

    private let pipe = Pipe()
    private var isCapturing = false
    private var originalStdout: Int32 = -1
    private var originalStderr: Int32 = -1

    private var stdoutBuffer: String = ""
    private var stdoutBatchScheduled: Bool = false
    private let stdoutBatchMaxBytes: Int = 32_768
    private var osLogTask: Task<Void, Never>?
    /// Where reading the system log starts; nil means at the time it is asked for.
    private var systemLogStart: Date?
    private let maxSystemLogBacklog: TimeInterval = 60

    /// Captures printed output and reads the system log, which costs CPU for as long as it runs.
    func startCapturing() {
        startCapturingOutput()
        guard osLogTask == nil else { return }
        let earliest = Date(timeIntervalSinceNow: -maxSystemLogBacklog)
        osLogTask = startOSLogStream(from: systemLogStart.map { max($0, earliest) } ?? Date())
    }

    /// Stops reading the system log while nothing receives it. The next start continues from here.
    func pauseSystemLog() {
        guard let osLogTask else { return }
        osLogTask.cancel()
        self.osLogTask = nil
        systemLogStart = Date()
    }

    /// Captures only what the app prints.
    func startCapturingOutput() {
        guard !isCapturing else { return }
        isCapturing = true
        systemLogStart = Date()

        // Capture stdout/stderr via dup2
        let pipeReadHandle = pipe.fileHandleForReading
        let pipeFileDescriptor = pipe.fileHandleForWriting.fileDescriptor

        // Save original stdout/stderr to restore/echo
        let stdoutFd = dup(STDOUT_FILENO)
        let stderrFd = dup(STDERR_FILENO)
        originalStdout = stdoutFd
        originalStderr = stderrFd

        dup2(pipeFileDescriptor, STDOUT_FILENO)
        dup2(pipeFileDescriptor, STDERR_FILENO)

        // stdio fully buffers a pipe, which would hold printed lines back until the buffer fills.
        fflush(stdout)
        setvbuf(stdout, nil, _IOLBF, 0)

        pipeReadHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { return }

            // Echo back to original stdout so it shows in Xcode console
            if stdoutFd != -1 {
                data.withUnsafeBytes { ptr in
                    _ = write(stdoutFd, ptr.baseAddress, data.count)
                }
            }

            guard let chunk = String(data: data, encoding: .utf8) else { return }
            Task { [weak self] in
                await self?.appendStdoutChunk(chunk)
            }
        }
    }

    private func appendStdoutChunk(_ chunk: String) {
        stdoutBuffer.append(chunk)
        if stdoutBuffer.count >= stdoutBatchMaxBytes {
            flushStdoutBuffer()
            return
        }
        if !stdoutBatchScheduled {
            stdoutBatchScheduled = true
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 100_000_000)
                await self?.flushStdoutBuffer()
            }
        }
    }

    private func flushStdoutBuffer() {
        stdoutBatchScheduled = false
        guard !stdoutBuffer.isEmpty else { return }
        let message = stdoutBuffer
        stdoutBuffer.removeAll(keepingCapacity: true)

        let maxLength = 10_000
        let trimmed = message.count > maxLength ? String(message.prefix(maxLength)) + "... (truncated in interceptor)" : message
        Snag.log(trimmed, level: "info", tag: "stdout")
    }
    
    func stopCapturing() {
        guard isCapturing else { return }
        isCapturing = false

        // Restore stdout/stderr
        if originalStdout != -1 {
            dup2(originalStdout, STDOUT_FILENO)
            close(originalStdout)
            originalStdout = -1
        }
        if originalStderr != -1 {
            dup2(originalStderr, STDERR_FILENO)
            close(originalStderr)
            originalStderr = -1
        }

        osLogTask?.cancel()
        osLogTask = nil
        systemLogStart = nil
        pipe.fileHandleForReading.readabilityHandler = nil
        flushStdoutBuffer()
    }

    private func startOSLogStream(from start: Date) -> Task<Void, Never> {
        // Use a detached task to avoid blocking the actor's executor with OSLogStore setup
        Task.detached(priority: .background) {
            do {
                var lastDate = start
                var ownConnections = SnagLogReaderConnections()
                let store = try OSLogStore(scope: .currentProcessIdentifier)
                
                while !Task.isCancelled {
                    do {
                        let position = store.position(date: lastDate)
                        let entries = try store.getEntries(at: position)
                        
                        for entry in entries {
                            if Task.isCancelled { return }
                            if entry.date <= lastDate { continue }
                            
                            if let logEntry = entry as? OSLogEntryLog,
                               !ownConnections.wrote(subsystem: logEntry.subsystem, message: logEntry.composedMessage) {
                                let message = logEntry.composedMessage
                                let level = SnagLogInterceptor.levelString(for: logEntry.level)
                                let tag = logEntry.subsystem.isEmpty ? logEntry.category : "\(logEntry.subsystem)/\(logEntry.category)"
                                
                                Snag.controller?.send(log: SnagLog(timestamp: entry.date, level: level, message: message, tag: tag))
                            }
                            
                            lastDate = entry.date
                        }
                    } catch {
                        Snag.internalDebugLog("Snag: Log stream error: \(error)")
                    }
                    
                    try? await Task.sleep(nanoseconds: 200_000_000) // 200ms polling
                }
            } catch {
                Snag.internalDebugLog("Snag: Failed to setup OSLogStore: \(error)")
            }
        }
    }
    
    private static func levelString(for level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: return "debug"
        case .info: return "info"
        case .notice: return "notice"
        case .error: return "error"
        case .fault: return "fault"
        case .undefined: return "unknown"
        @unknown default: return "unknown"
        }
    }
}
