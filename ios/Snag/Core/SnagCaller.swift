import Darwin
import Foundation

/// Finds the app's functions that led to a request.
enum SnagCaller {

    /// Deep enough to get past URLSession and a networking library.
    private static let maxDepth = 48

    /// The current call stack, innermost first, or the awaiting functions inside a Swift task.
    /// Runs on the app's thread, so it only collects addresses.
    static func capture() -> [UInt] {
        withUnsafeTemporaryAllocation(of: UnsafeMutableRawPointer?.self, capacity: maxDepth) { frames in
            guard let base = frames.baseAddress else { return [] }
            var task: UInt32 = 0
            let count = backtrace_async(base, maxDepth, &task)
            return frames.prefix(count).map { UInt(bitPattern: $0) }
        }
    }

    /// Turns addresses into linker symbols of the app's own code. The desktop app makes them readable.
    struct Symbols {
        private static let maxNames = 12
        private static let maxLength = 400
        private static let maxCached = 4_096

        private let folder = Self.path(Bundle.main.bundlePath) + "/"
        /// Nil for an address outside the app's code. A lookup reads the whole symbol table, so each is done once.
        private var known: [UInt: String?] = [:]

        /// Nil when no frame belongs to the app, such as in React Native.
        mutating func names(of addresses: [UInt]) -> [String]? {
            var names: [String] = []
            for address in addresses where names.count < Self.maxNames {
                if let name = name(of: address) { names.append(name) }
            }
            return names.isEmpty ? nil : names
        }

        private mutating func name(of address: UInt) -> String? {
            if let found = known[address] { return found }
            if known.count >= Self.maxCached { known.removeAll() }
            let found = lookUp(address)
            known[address] = .some(found)
            return found
        }

        private func lookUp(_ address: UInt) -> String? {
            // A return address points after the call, which can already be the next function.
            guard address > 1, let pointer = UnsafeRawPointer(bitPattern: address - 1) else { return nil }
            var info = Dl_info()
            guard dladdr(pointer, &info) != 0, let file = info.dli_fname, let symbol = info.dli_sname else { return nil }
            let path = Self.path(String(cString: file))
            guard path.hasPrefix(folder), !(path as NSString).lastPathComponent.hasPrefix("libswift") else { return nil }
            let name = String(cString: symbol)
            return Self.isAppCode(name) ? String(name.prefix(Self.maxLength)) : nil
        }

        static func isAppCode(_ symbol: String) -> Bool {
            // The SDK's own module, what it adds to other modules' types, and copies of standard library functions.
            !symbol.hasPrefix("$s4Snag") && !symbol.contains("4SnagE") && !symbol.hasPrefix("$ss")
        }

        /// The system writes one folder both with and without `/private`.
        private static func path(_ path: String) -> String {
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }
    }
}
