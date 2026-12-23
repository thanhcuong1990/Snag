import Foundation

/// Lays JSON out for reading. Works on the text, so keys keep their order and numbers their digits.
enum JSONText {

    /// Nil when `data` is not a JSON object or array.
    nonisolated static func pretty(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.boundedObject(with: data) else { return nil }
        // JSON can also arrive as UTF-16 or UTF-32, whose zero bytes are valid UTF-8 too.
        if !data.contains(0), String(data: data, encoding: .utf8) != nil { return layOut(Array(data)) }
        guard let encoded = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return layOut(Array(encoded))
    }

    private nonisolated static func layOut(_ source: [UInt8]) -> String {
        var output: [UInt8] = []
        output.reserveCapacity(source.count * 2)
        var depth = 0
        var index = source.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0

        func newLine() {
            output.append(UInt8(ascii: "\n"))
            output.append(contentsOf: repeatElement(UInt8(ascii: " "), count: depth * 2))
        }
        func isSpace(_ byte: UInt8) -> Bool { [0x20, 0x09, 0x0A, 0x0D].contains(byte) }

        while index < source.count {
            let byte = source[index]
            index += 1
            switch byte {
            case UInt8(ascii: "\""):
                output.append(byte)
                index = copyString(source, from: index, into: &output)
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                output.append(byte)
                while index < source.count, isSpace(source[index]) { index += 1 }
                if index < source.count, source[index] == byte + 2 {
                    output.append(source[index])
                    index += 1
                } else {
                    depth += 1
                    newLine()
                }
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                depth -= 1
                newLine()
                output.append(byte)
            case UInt8(ascii: ","):
                output.append(byte)
                newLine()
            case UInt8(ascii: ":"):
                output.append(contentsOf: [byte, UInt8(ascii: " ")])
            case _ where isSpace(byte):
                break
            default:
                output.append(byte)
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Copies up to and including the closing quote. `\/` and escaped letters become readable.
    private nonisolated static func copyString(_ source: [UInt8], from start: Int, into output: inout [UInt8]) -> Int {
        var index = start
        while index < source.count {
            let byte = source[index]
            guard byte == UInt8(ascii: "\\"), index + 1 < source.count else {
                output.append(byte)
                index += 1
                if byte == UInt8(ascii: "\"") { break }
                continue
            }
            if source[index + 1] == UInt8(ascii: "/") {
                output.append(UInt8(ascii: "/"))
                index += 2
            } else if let (scalar, length) = escapedScalar(source, at: index) {
                output.append(contentsOf: Array(String(scalar).utf8))
                index += length
            } else {
                output.append(contentsOf: source[index...(index + 1)])
                index += 2
            }
        }
        return index
    }

    /// The character of a `\u` escape, or nil when JSON needs it to stay escaped.
    private nonisolated static func escapedScalar(_ source: [UInt8], at index: Int) -> (Unicode.Scalar, Int)? {
        func unit(at index: Int) -> UInt32? {
            guard index + 6 <= source.count, source[index] == UInt8(ascii: "\\"),
                  source[index + 1] == UInt8(ascii: "u") else { return nil }
            return UInt32(String(decoding: source[(index + 2)..<(index + 6)], as: UTF8.self), radix: 16)
        }
        guard let first = unit(at: index) else { return nil }
        if (0xD800..<0xDC00).contains(first), let second = unit(at: index + 6), (0xDC00..<0xE000).contains(second) {
            return Unicode.Scalar(0x10000 + (first - 0xD800) << 10 + (second - 0xDC00)).map { ($0, 12) }
        }
        guard let scalar = Unicode.Scalar(first), scalar.properties.generalCategory != .control,
              scalar != "\"", scalar != "\\" else { return nil }
        return (scalar, 6)
    }
}
