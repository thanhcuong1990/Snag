import Foundation

import os

@objc(Snag)
public class Snag: NSObject {

    private static let running = OSAllocatedUnfairLock<SnagController?>(initialState: nil)

    @MainActor
    private static weak var securityDelegate: SnagSecurityDelegate?

    static var controller: SnagController? { running.withLock { $0 } }

    static var isInternalLoggingEnabled: Bool {
        controller?.isInternalLoggingEnabled == true
    }

    @MainActor
    @objc public static func start() {
        start(configuration: SnagConfiguration.defaultConfiguration)
    }
    
    @objc public static func isEnabled() -> Bool {
        return controller != nil
    }

    @objc public static func resetTrustedServers() {
        SnagTrustStore.shared.resetAll()
    }

    @objc public static func metrics() -> SnagMetrics {
        if let controller = controller {
            return controller.metricsSnapshot()
        }

        let trust = SnagTrustStore.shared.metricsSnapshot()
        return SnagMetrics(
            preAuthQueue: SnagQueueMetrics(queuedPackets: 0, droppedPackets: 0, enqueuedPackets: 0),
            trust: SnagTrustMetrics(
                trustedServerCount: trust.trustedServerCount,
                mismatchCount: trust.mismatchCount
            )
        )
    }
    
    /// Starts Snag once; later calls are ignored.
    @MainActor
    public static func start(configuration: SnagConfiguration) {
        guard controller == nil else { return }

        securityDelegate = configuration.securityDelegate
        let controller = SnagController(settings: configuration.settings)
        running.withLock { $0 = controller }
        controller.start()

        if configuration.enableLogs {
            enableAutoLogCapture()
        }
    }

    @MainActor
    static func reportIdentityMismatch(serverKey: String, expected: String, actual: String) {
        securityDelegate?.snagDidDetectIdentityMismatch(
            serverKey: serverKey,
            expectedFingerprint: expected,
            actualFingerprint: actual,
            recoveryHint: "Call Snag.resetTrustedServers() after confirming the trusted server identity."
        )
    }
    
    @objc public static func log(_ message: String, level: String = "info", tag: String? = nil, details: [String: String]? = nil) {
        let log = SnagLog(level: level, message: message, tag: tag, details: details)
        controller?.send(log: log)
    }
    
    /// Simplified log for React Native zero-config hook
    @objc public static func logRN(_ message: String, level: String) {
        self.log(message, level: level, tag: "React Native")
    }
    
    /// Captures printed output now, and the system log once the desktop app asks for logs.
    public static func enableAutoLogCapture() {
        Task {
            await SnagLogInterceptor.shared.startCapturingOutput()
        }
    }

    static func internalDebugLog(_ message: @autoclosure () -> String) {
        guard isInternalLoggingEnabled else { return }
        print(message())
    }

    static func internalErrorLog(_ message: @autoclosure () -> String) {
        guard isInternalLoggingEnabled else { return }
        print(message())
    }
}
