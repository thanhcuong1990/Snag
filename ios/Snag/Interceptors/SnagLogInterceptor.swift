@preconcurrency import Darwin
import Foundation
import os
import OSLog

@available(iOS 15.0, *)
actor SnagLogInterceptor {

    static let shared = SnagLogInterceptor()

    private let pipe = Pipe()
    private var isCapturing = false
    /// Each closes its descriptor when its last user lets go, so a late write never reaches a reused one.
    private var originalStdout: FileHandle?
    private var originalStderr: FileHandle?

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
        let echo = Self.duplicate(STDOUT_FILENO)
        originalStdout = echo
        originalStderr = Self.duplicate(STDERR_FILENO)

        // Starting and stopping interrupt a print that waits for room in a pipe, and the signal for that would end the app.
        for descriptor in [pipeFileDescriptor, STDOUT_FILENO, STDERR_FILENO] {
            _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
        }

        dup2(pipeFileDescriptor, STDOUT_FILENO)
        dup2(pipeFileDescriptor, STDERR_FILENO)

        // stdio fully buffers a pipe, which would hold printed lines back until the buffer fills.
        fflush(stdout)
        setvbuf(stdout, nil, _IOLBF, 0)

        let unread = OSAllocatedUnfairLock(initialState: Data())
        pipeReadHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { return }

            // Echo back to original stdout so it shows in Xcode console
            if let echo {
                withExtendedLifetime(echo) {
                    data.withUnsafeBytes { ptr in
                        _ = write(echo.fileDescriptor, ptr.baseAddress, data.count)
                    }
                }
            }

            let chunk = unread.withLock { Self.text(adding: data, to: &$0) }
            Task { [weak self] in
                await self?.appendStdoutChunk(chunk)
            }
        }
    }

    /// A read can end inside a character, whose bytes then stay in `unread` for the next one.
    static func text(adding data: Data, to unread: inout Data) -> String {
        unread.append(data)
        let tail = unread.suffix(3)
        var end = unread.endIndex
        if let lead = tail.lastIndex(where: { $0 & 0b1100_0000 != 0b1000_0000 }) {
            let length = switch unread[lead] {
            case 0b1100_0000..<0b1110_0000: 2
            case 0b1110_0000..<0b1111_0000: 3
            case 0b1111_0000...: 4
            default: 1
            }
            if unread.endIndex - lead < length { end = lead }
        }
        let text = String(decoding: unread[..<end], as: UTF8.self)
        unread = Data(unread[end...])
        return text
    }

    private static func duplicate(_ descriptor: Int32) -> FileHandle? {
        let copy = dup(descriptor)
        return copy == -1 ? nil : FileHandle(fileDescriptor: copy, closeOnDealloc: true)
    }

    private func appendStdoutChunk(_ chunk: String) {
        guard isCapturing else { return }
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
        if let originalStdout { dup2(originalStdout.fileDescriptor, STDOUT_FILENO) }
        if let originalStderr { dup2(originalStderr.fileDescriptor, STDERR_FILENO) }
        originalStdout = nil
        originalStderr = nil

        osLogTask?.cancel()
        osLogTask = nil
        systemLogStart = nil
        flushStdoutBuffer()
        // The pipe keeps its reader, so what the app printed last still reaches the console.
    }

    private func startOSLogStream(from start: Date) -> Task<Void, Never> {
        // Use a detached task to avoid blocking the actor's executor with OSLogStore setup
        Task.detached(priority: .background) {
            do {
                var lastDate = start
                var ownConnections = SnagLogReaderConnections()
                let store = try OSLogStore(scope: .currentProcessIdentifier)
                
                while !Task.isCancelled {
                    let began = ContinuousClock.now
                    do {
                        for entry in try Self.entries(in: store, after: lastDate) {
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
                    
                    try? await Task.sleep(for: Self.pause(after: ContinuousClock.now - began))
                }
            } catch {
                Snag.internalDebugLog("Snag: Failed to setup OSLogStore: \(error)")
            }
        }
    }
    
    /// The system reads an app's log from its start even when given a position, so the date has to filter it.
    static func entries(in store: OSLogStore, after date: Date) throws -> AnySequence<OSLogEntry> {
        try store.getEntries(matching: NSPredicate(format: "date > %@", date as NSDate))
    }

    /// Every read costs more the longer the app's log is, so a slow one is followed by a longer pause.
    static func pause(after reading: Duration) -> Duration { min(max(.milliseconds(200), reading * 2), .seconds(5)) }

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
