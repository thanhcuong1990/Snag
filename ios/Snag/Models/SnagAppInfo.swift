import Foundation

public struct SnagAppInfo: Codable, Sendable {
    public var bundleId: String?
    public var isReactNative: Bool = false
    /// Whether this SDK answers requests from the desktop app's mock rules.
    public var supportsMocks: Bool?
    /// Whether this SDK follows the desktop app's bad day and replay settings.
    public var supportsSimulation: Bool?
    
    public init(bundleId: String? = nil, isReactNative: Bool = false, supportsMocks: Bool? = nil, supportsSimulation: Bool? = nil) {
        self.bundleId = bundleId
        self.isReactNative = isReactNative
        self.supportsMocks = supportsMocks
        self.supportsSimulation = supportsSimulation
    }
}
