import Foundation

/// What tells one item on disk from another. A deleted file's inode number can
/// be handed to a new file, so identity also needs the creation date.
public struct FileFingerprint: Hashable, Sendable, Codable {
    /// Missing for an empty file on exFAT and FAT, which number files by
    /// where their contents begin.
    let inode: UInt64?
    let created: Date?

    init(inode: UInt64?, created: Date?) {
        self.inode = inode
        self.created = created
    }

    init(_ values: URLResourceValues) {
        self.init(inode: values.fileIdentifier, created: values.creationDate)
    }

    /// Whether equal fingerprints prove two paths lead to one item. A creation
    /// date alone does not: files copied together share it.
    var isCertain: Bool { inode != nil }
}
