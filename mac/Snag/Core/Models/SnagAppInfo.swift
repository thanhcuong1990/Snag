import Cocoa

struct SnagAppInfo: Codable, Equatable {
    var bundleId: String?
    var isReactNative: Bool = false
    /// Nil from an SDK that has no mock support.
    var supportsMocks: Bool?
    /// Nil from an SDK that has no bad day and replay support.
    var supportsSimulation: Bool?
}
