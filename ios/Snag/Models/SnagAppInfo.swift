import Foundation

public struct SnagAppInfo: Codable, Sendable {
    public var bundleId: String?
    public var isReactNative: Bool = false
    /// Whether this SDK answers requests from the desktop app's mock rules.
    public var supportsMocks: Bool?
    /// Whether this SDK follows the desktop app's bad day and replay settings.
    public var supportsSimulation: Bool?
    /// Whether this SDK sends pictures of the app's screen when the desktop app asks.
    var supportsScreenshots: Bool?
    /// Another one each time the app starts, so the desktop app can tell a restart from a lost connection.
    public private(set) var launchId: String? = Self.currentLaunchId

    private static let currentLaunchId = UUID().uuidString

    public init(bundleId: String? = nil, isReactNative: Bool = false, supportsMocks: Bool? = nil, supportsSimulation: Bool? = nil) {
        self.bundleId = bundleId
        self.isReactNative = isReactNative
        self.supportsMocks = supportsMocks
        self.supportsSimulation = supportsSimulation
    }
}
