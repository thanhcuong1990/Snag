import Foundation

/// Tells which requests belong to one video or song. A player loads it in pieces, from addresses that
/// can have nothing in common but the playlist that lists them.
struct MediaStreams {

    /// Which playlist listed an address. Addresses have no query, because its signature changes with every play.
    private var playlists: [String: String] = [:]

    /// A live stream lists new pieces for as long as it plays.
    static let maxAddresses = 20_000
    static let maxPlaylistBytes = 1_048_576

    private static let playlistExtensions: Set<String> = ["m3u8", "mpd"]
    private static let pieceExtensions: Set<String> = ["ts", "m4s", "cmfv", "cmfa"]

    /// The address of the video or song `info` loads a part of, or nil when it is something else.
    mutating func stream(of info: SnagRequestInfo) -> String? {
        guard let url = info.url, let address = Self.address(url) else { return nil }
        let file = address.split(separator: "/").last ?? ""
        let fileExtension = file.split(separator: ".").last?.lowercased() ?? ""
        let type = info.responseContentType?.lowercased() ?? ""
        if Self.playlistExtensions.contains(fileExtension) || type.contains("mpegurl") {
            readPlaylist(info, at: url, address: address)
            return first(address)
        }
        if playlists[address] != nil { return first(address) }
        // The pieces of one video share a folder when its playlist was not captured.
        if Self.pieceExtensions.contains(fileExtension) { return String(address.dropLast(file.count)) }
        // A player also asks for one file in several ranges.
        return type.hasPrefix("video/") || type.hasPrefix("audio/") ? address : nil
    }

    private mutating func readPlaylist(_ info: SnagRequestInfo, at url: String, address: String) {
        guard info.hasResponseData, info.responseDataByteCount <= Self.maxPlaylistBytes, let base = URL(string: url),
              let data = info.responseBodyData, let text = String(data: data, encoding: .utf8), text.hasPrefix("#EXTM3U")
        else { return }
        for listed in Self.addresses(in: text, base: base) where listed != address {
            if playlists.count >= Self.maxAddresses { playlists.removeAll() }
            playlists[listed] = address
        }
    }

    /// Follows the playlists that list each other up to the one the app asked for.
    private func first(_ address: String) -> String {
        var address = address
        // A playlist of versions, one of its versions and the pieces. More would be a loop.
        for _ in 0..<3 {
            guard let playlist = playlists[address] else { break }
            address = playlist
        }
        return address
    }

    private static func addresses(in playlist: String, base: URL) -> [String] {
        playlist.split(whereSeparator: \.isNewline).compactMap { line in
            let link: Substring
            if line.hasPrefix("#") {
                guard let start = line.range(of: "URI=\"")?.upperBound else { return nil }
                link = line[start...].prefix { $0 != "\"" }
            } else {
                link = line
            }
            return URL(string: String(link), relativeTo: base).flatMap { address($0.absoluteString) }
        }
    }

    private static func address(_ url: String) -> String? {
        let address = url.prefix { $0 != "?" && $0 != "#" }
        return address.isEmpty ? nil : String(address)
    }
}
