import Cocoa

struct SnagControl: Codable {
    var type: String // "hello", "auth_success", "data", "appInfoRequest", etc.
    
    // Handshake Fields
    var deviceId: String? // For "hello"
    var authMode: String? // "encrypted" or "cleartext" (For "auth_success")
    
    // Encrypted Data
    var encryptedPayload: Data?
    var encryptedNonce: Data?
    
    // Legacy / Other
    var appInfo: SnagAppInfo?
    var shouldStreamLogs: Bool?

    /// Every mock rule that is on for the app; replaces the ones sent before.
    var mockRules: [MockRuleMessage]?

    /// The conditions the app runs under; replaces the ones sent before.
    var simulation: SimulationMessage?

    var screenshot: ScreenshotMessage?

    /// Sent in "auth_success": this app answers "ping" with "pong", after everything the client sent before it.
    var answersPings: Bool?
}
