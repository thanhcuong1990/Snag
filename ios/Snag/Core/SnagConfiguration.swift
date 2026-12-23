import Foundation

@objc public protocol SnagSecurityDelegate: AnyObject {
    /// Called on the main thread.
    func snagDidDetectIdentityMismatch(
        serverKey: String,
        expectedFingerprint: String,
        actualFingerprint: String,
        recoveryHint: String
    )
}

/// Options for `Snag.start(configuration:)`, read once at start.
@MainActor
public class SnagConfiguration {
    public var project: SnagProject?
    public var device: SnagDevice?

    public weak var carrierDelegate: SnagCarrierDelegate?
    public weak var securityDelegate: SnagSecurityDelegate?

    var netservicePort: UInt16 = 0
    var netserviceType: String?
    var netserviceDomain: String?
    var netserviceName: String?

    var deepLinkStarterURL: String?
    var publicKeyName: String?

    public var enableLogs: Bool = true
    public var enableInternalLogging: Bool = false
    public var isSecurityEnabled: Bool = true

    public var maxBodyCaptureBytes: Int = 1_048_576

    /// Lets the desktop app answer this app's requests with mock responses.
    /// Starts as `SnagMocksEnabled` in Info.plist, or true without that key.
    public var allowsMocks: Bool

    /// Lets the desktop app take pictures of this app's screen while someone records a story there.
    /// Starts as `SnagScreenshotsEnabled` in Info.plist, or true without that key.
    public var allowsScreenshots: Bool

    /// A new configuration with this app's project and device details.
    public static var defaultConfiguration: SnagConfiguration {
        SnagConfiguration()
    }

    /// The desktop app's Bonjour service plus this app's project and device details.
    public init() {
        allowsMocks = Bundle.main.object(forInfoDictionaryKey: "SnagMocksEnabled") as? Bool ?? true
        allowsScreenshots = Bundle.main.object(forInfoDictionaryKey: "SnagScreenshotsEnabled") as? Bool ?? true

        var project = SnagProject()
        project.name = SnagUtility.projectName()
        project.bundleId = SnagUtility.bundleId()

        var device = SnagDevice()
        device.id = SnagUtility.deviceId()
        device.name = SnagUtility.deviceName()
        device.description = SnagUtility.deviceDescription()
        device.hostName = SnagUtility.hostName()
        device.hostMachine = SnagUtility.hostMachine()

        self.project = project
        self.device = device

        self.netservicePort = 43435
        self.netserviceDomain = ""
        self.netserviceType = "_Snag._tcp"
        self.netserviceName = ""
    }

    var settings: SnagSettings {
        SnagSettings(
            project: project,
            device: device,
            carrierDelegate: carrierDelegate,
            serviceType: netserviceType,
            serviceDomain: netserviceDomain,
            isSecurityEnabled: isSecurityEnabled,
            maxBodyCaptureBytes: max(0, maxBodyCaptureBytes),
            enableInternalLogging: enableInternalLogging,
            allowsMocks: allowsMocks,
            allowsScreenshots: allowsScreenshots
        )
    }
}

/// What the SDK's queue needs from a configuration, copied at start.
struct SnagSettings: Sendable {
    var project: SnagProject?
    var device: SnagDevice?
    weak var carrierDelegate: (any SnagCarrierDelegate)?
    let serviceType: String?
    let serviceDomain: String?
    let isSecurityEnabled: Bool
    let maxBodyCaptureBytes: Int
    let enableInternalLogging: Bool
    let allowsMocks: Bool
    let allowsScreenshots: Bool
}
