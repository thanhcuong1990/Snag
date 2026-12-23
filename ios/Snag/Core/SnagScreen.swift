import CryptoKit
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Takes pictures of the app's own windows for the desktop app.
enum SnagScreen {

    /// The longest side of a picture, in pixels.
    private static let maxPixels: CGFloat = 1_300
    private static let quality: CGFloat = 0.6

    /// Only drawing happens on the main thread.
    static func capture(knownHash: String?) async -> SnagScreenshot {
        #if canImport(UIKit) && !os(watchOS)
        let takenAt = Date().timeIntervalSince1970
        guard await !isScrolling else { return SnagScreenshot(status: .unchanged, hash: knownHash, takenAt: takenAt) }
        guard let picture = await draw(), let data = picture.jpegData(compressionQuality: quality) else {
            return SnagScreenshot(status: .inactive, takenAt: takenAt)
        }
        let hash = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        guard hash != knownHash else { return SnagScreenshot(status: .unchanged, hash: hash, takenAt: takenAt) }
        return SnagScreenshot(status: .taken, image: data, hash: hash, takenAt: takenAt)
        #else
        return SnagScreenshot(status: .inactive)
        #endif
    }

    #if canImport(UIKit) && !os(watchOS)
    /// Drawing takes longer than one frame, which would show in a scroll.
    @MainActor
    private static var isScrolling: Bool { RunLoop.main.currentMode == .tracking }

    /// Nil while the app is in the background.
    @MainActor
    private static func draw() -> UIImage? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return nil }
        let windows = scene.windows.filter { !$0.isHidden && $0.alpha > 0 }.sorted { $0.windowLevel < $1.windowLevel }
        let size = scene.coordinateSpace.bounds.size
        guard !windows.isEmpty, size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(1.5, maxPixels / max(size.width, size.height))
        format.opaque = true
        // Wide colour takes twice the memory and is lost in the JPEG.
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            for window in windows { window.drawHierarchy(in: window.frame, afterScreenUpdates: false) }
        }
    }
    #endif
}
