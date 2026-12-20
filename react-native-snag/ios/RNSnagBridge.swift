import Foundation
import Snag

@objc public class RNSnagBridge: NSObject {
  @MainActor
  @objc public static func start() {
    Snag.start()
  }

  @objc public static func log(_ message: String, level: String, tag: String) {
    Snag.log(message, level: level, tag: tag)
  }

  @objc public static func isEnabled() -> Bool {
    return Snag.isEnabled()
  }
}
