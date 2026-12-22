import Cocoa

struct SnagAppInfo: Codable, Equatable {
    var bundleId: String?
    var isReactNative: Bool = false
    /// Nil from an SDK that has no mock support.
    var supportsMocks: Bool?
}
