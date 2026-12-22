import Foundation

/// Folders for files that hold captured traffic.
enum PrivateFolder {

    /// Creates `folder` if needed, readable by the user only and left out of backups.
    nonisolated static func create(_ folder: URL) throws {
        var folder = folder
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try folder.setResourceValues(resources)
    }
}
