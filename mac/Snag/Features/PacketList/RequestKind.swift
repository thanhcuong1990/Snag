import Foundation

enum RequestKind: Equatable {
    case api
    /// Images, video and audio.
    case media
    /// Scripts, styles, fonts and documents.
    case asset

    private nonisolated static let mediaExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "heif", "bmp", "tiff", "tif", "svg", "ico",
        "mp4", "m4v", "mov", "webm", "mkv", "avi", "mpeg", "mpg", "m3u8", "ts",
        "mp3", "m4a", "aac", "wav", "ogg", "oga", "flac", "opus"
    ]

    private nonisolated static let assetExtensions: Set<String> = [
        "js", "mjs", "css", "woff", "woff2", "ttf", "otf", "eot", "map", "json", "pdf"
    ]

    nonisolated static func isMedia(path: Substring) -> Bool {
        pathExtension(path).map(mediaExtensions.contains) ?? false
    }

    /// The response's content type decides; the path's extension does when there is none.
    init(contentType: String?, url: String?) {
        if let type = contentType?.lowercased() {
            if ["image", "video", "audio"].contains(where: type.contains) {
                self = .media
            } else if ["javascript", "css", "font"].contains(where: type.contains) {
                self = .asset
            } else {
                self = .api
            }
            return
        }
        guard let path = url?.prefix(while: { $0 != "?" && $0 != "#" }), let ext = Self.pathExtension(path) else {
            self = .api
            return
        }
        self = Self.mediaExtensions.contains(ext) ? .media : Self.assetExtensions.contains(ext) ? .asset : .api
    }

    private nonisolated static func pathExtension(_ path: Substring) -> String? {
        let file = path.split(separator: "/", omittingEmptySubsequences: false).last ?? path
        guard let dot = file.lastIndex(of: "."), file.index(after: dot) < file.endIndex else { return nil }
        return file[file.index(after: dot)...].lowercased()
    }
}

extension SnagPacket {
    var kind: RequestKind {
        guard let info = requestInfo else { return .api }
        if let cached = kindCache, cached.source === info { return cached.kind }
        let kind = RequestKind(contentType: info.responseContentType, url: info.url)
        kindCache = (info, kind)
        return kind
    }
}
