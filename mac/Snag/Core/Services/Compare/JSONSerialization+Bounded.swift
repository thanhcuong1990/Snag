import Foundation

extension JSONSerialization {

    /// Foundation parses nested values recursively. About 500 levels overflow the stack of a background thread.
    nonisolated static let maxNesting = 128

    struct NestingError: LocalizedError {
        var errorDescription: String? { "The JSON is nested more than \(JSONSerialization.maxNesting) levels deep." }
    }

    /// Like `jsonObject(with:options:)`, but throws for JSON that is too deep to parse on any thread.
    nonisolated static func boundedObject(with data: Data, options: ReadingOptions = []) throws -> Any {
        guard nesting(of: data) <= maxNesting else { throw NestingError() }
        return try jsonObject(with: data, options: options)
    }

    private nonisolated static func nesting(of data: Data) -> Int {
        // UTF-16 text can hold the byte of a quote anywhere, so strings are not skipped there.
        let skipsStrings = !data.contains(0)
        return data.withUnsafeBytes { bytes in
            var depth = 0, deepest = 0
            var isInString = false, isEscaped = false
            for byte in bytes {
                if isInString {
                    if isEscaped { isEscaped = false }
                    else if byte == UInt8(ascii: "\\") { isEscaped = true }
                    else if byte == UInt8(ascii: "\"") { isInString = false }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\"") where skipsStrings: isInString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    deepest = max(deepest, depth)
                case UInt8(ascii: "}"), UInt8(ascii: "]"): depth = max(0, depth - 1)
                default: break
                }
            }
            return deepest
        }
    }
}
