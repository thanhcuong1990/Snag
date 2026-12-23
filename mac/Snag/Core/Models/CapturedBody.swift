import Foundation

/// A body as the device sent it, in base64. Kept compressed, because most bodies are never opened.
nonisolated struct CapturedBody: Sendable {

    private enum Storage {
        case base64(String)
        case plain(Data)
        case compressed(Data)
    }

    /// Smaller bodies would save too little to be worth the work.
    static let minimumCompressedSize = 1_024

    /// The size of the decoded body. Zero when the text is not valid base64.
    let byteCount: Int
    private let storage: Storage

    init(base64: String) {
        // Text that would not come back the same is kept as it is.
        guard let data = Data(base64Encoded: base64), base64.utf8.count == (data.count + 2) / 3 * 4 else {
            byteCount = Data(base64Encoded: base64)?.count ?? 0
            storage = .base64(base64)
            return
        }
        byteCount = data.count
        if data.count < Self.minimumCompressedSize {
            storage = .base64(base64)
        } else if let compressed = Self.compressed(data) {
            storage = .compressed(compressed)
        } else {
            storage = .plain(data)
        }
    }

    /// Nil when the text is not valid base64.
    var data: Data? {
        switch storage {
        case .base64(let text): Data(base64Encoded: text)
        case .plain(let data): data
        case .compressed(let compressed): Self.decompressed(compressed)
        }
    }

    var base64: String {
        switch storage {
        case .base64(let text): text
        case .plain(let data): data.base64EncodedString()
        case .compressed(let compressed): Self.decompressed(compressed).base64EncodedString()
        }
    }

    /// Nil for bodies that do not get smaller, such as images.
    private static func compressed(_ data: Data) -> Data? {
        // The pool frees Foundation's temporary copies at once, also while a search reads every body.
        autoreleasepool {
            guard let compressed = try? (data as NSData).compressed(using: .lz4),
                  compressed.length < data.count / 10 * 9 else { return nil }
            return Data(compressed)
        }
    }

    private static func decompressed(_ compressed: Data) -> Data {
        autoreleasepool {
            do {
                return try (compressed as NSData).decompressed(using: .lz4) as Data
            } catch {
                preconditionFailure("A body compressed in memory failed to decompress: \(error)")
            }
        }
    }
}
