import Cocoa

struct SnagAppInfo: Codable, Equatable {
    var bundleId: String?
    var isReactNative: Bool = false
    /// Nil from an SDK that has no mock support.
    var supportsMocks: Bool?
    /// Nil from an SDK that has no bad day and replay support.
    var supportsSimulation: Bool?
    /// Nil from an SDK that cannot send pictures of the app's screen.
    var supportsScreenshots: Bool?
    /// Another one each time the app starts. Nil from an older SDK.
    var launchId: String?
}
