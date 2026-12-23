import Foundation

/// Reads and writes saved sessions. Each has a small file that describes it and one with its responses,
/// so listing them does not read every body.
struct SessionFiles: Sendable {

    let folder: URL

    static var standard: SessionFiles {
        SessionFiles(folder: CaptureControl.supportDirectory.appendingPathComponent("Sessions", isDirectory: true))
    }

    private static let infoSuffix = ".info.json"
    private static let entriesSuffix = ".responses.json"

    /// Newest first.
    func list() throws -> [SavedSession.Info] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(Self.infoSuffix) }
            .map { try JSONDecoder().decode(SavedSession.Info.self, from: Data(contentsOf: $0)) }
            .sorted { $0.savedAt > $1.savedAt }
    }

    func write(_ session: SavedSession) throws {
        try PrivateFolder.create(folder)
        // The description last, so a session that is listed has its responses.
        try write(session.entries, to: url(session.info.id, Self.entriesSuffix))
        try write(session.info, to: url(session.info.id, Self.infoSuffix))
    }

    func entries(of id: String) throws -> [SavedSession.Entry] {
        try JSONDecoder().decode([SavedSession.Entry].self, from: Data(contentsOf: url(id, Self.entriesSuffix)))
    }

    func remove(_ id: String) throws {
        for suffix in [Self.infoSuffix, Self.entriesSuffix] {
            try FileManager.default.removeItem(at: url(id, suffix))
        }
    }

    private func url(_ id: String, _ suffix: String) -> URL { folder.appendingPathComponent(id + suffix) }

    private func write(_ value: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
