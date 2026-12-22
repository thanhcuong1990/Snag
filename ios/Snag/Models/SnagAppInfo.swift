import Foundation

public struct SnagAppInfo: Codable, Sendable {
    public var bundleId: String?
    public var isReactNative: Bool = false
    /// Whether this SDK answers requests from the desktop app's mock rules.
    public var supportsMocks: Bool?
    
    public init(bundleId: String? = nil, isReactNative: Bool = false, supportsMocks: Bool? = nil) {
        self.bundleId = bundleId
        self.isReactNative = isReactNative
        self.supportsMocks = supportsMocks
    }
}
