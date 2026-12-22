import Foundation

/// Recognizes the XPC messages iOS logs each time Snag reads the system log.
/// Only the activation names the log service; later messages carry just the connection's address.
struct SnagLogReaderConnections {

    private var open: Set<Substring> = []

    /// Whether the entry is about one of Snag's own log-reading connections.
    mutating func wrote(subsystem: String, message: String) -> Bool {
        guard subsystem == "com.apple.xpc", message.hasPrefix("["), let end = message.firstIndex(of: "]") else {
            return false
        }
        let address = message[...end]
        if message.contains("activating connection") {
            guard message.hasSuffix("name=com.apple.OSLogService") else {
                open.remove(address)
                return false
            }
            open.insert(address)
            return true
        }
        guard open.contains(address) else { return false }
        if message.contains("invalidated") { open.remove(address) }
        return true
    }
}
