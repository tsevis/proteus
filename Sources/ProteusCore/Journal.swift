import Foundation

/// One item an action moved: where it was, and where it is now.
public struct JournalEntry: Codable, Sendable, Hashable {
    public let original: URL
    public let current: URL
    public let fileID: FileFingerprint
}

/// A record of the last action, enough to put every item back.
public struct Journal: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case rename, trash }

    public let kind: Kind
    public let date: Date
    public let entries: [JournalEntry]

    public init(kind: Kind, date: Date = Date(), entries: [JournalEntry]) {
        self.kind = kind
        self.date = date
        self.entries = entries
    }

    /// Puts items back where they were, newest move first. Renames were made
    /// deepest-first, so going backwards restores a folder's name before the
    /// items inside it, and every recorded path is valid when its turn comes.
    ///
    /// Nothing is moved if it has been touched since: an item that is no
    /// longer where the journal left it, or whose old name is now taken, is
    /// reported and left alone.
    ///
    /// The outcome's journal holds the entries that could not be put back, so
    /// they can be tried again once whatever stood in the way is gone.
    ///
    /// Entries at the same depth are put back together by `MoveSet`, so a
    /// shift or a swap is undone as safely as it was done.
    public func undo() -> ActionOutcome {
        let moves = entries.enumerated().reversed().map { index, entry in
            PlannedMove(source: entry.current, destination: entry.original, fileID: entry.fileID, tag: index)
        }
        let results = Self.levels(moves).flatMap(MoveSet.perform)
        let failed = results.filter { $0.error != nil }
        // An entry not put back stays, at wherever its item now is (a
        // temporary name, if it was stranded half-way through a swap).
        let stillThere = Dictionary(failed.map { ($0.move.tag, $0.location) }, uniquingKeysWith: { first, _ in first })
        let kept = entries.enumerated().compactMap { index, entry -> JournalEntry? in
            guard let location = stillThere[index] else { return nil }
            return JournalEntry(original: entry.original, current: location ?? entry.current, fileID: entry.fileID)
        }
        let failures = failed.compactMap { result in result.error.map { "\(result.move.label): \($0.localizedDescription)" } }
        return ActionOutcome(report: ActionReport(succeeded: results.count - failed.count, failures: failures),
                             journal: Journal(kind: kind, date: date, entries: kept))
    }

    /// Splits moves into runs of equal depth (of where each item goes back
    /// to), keeping their order: shallowest first when undoing a rename.
    private static func levels(_ moves: [PlannedMove]) -> [[PlannedMove]] {
        moves.reduce(into: [[PlannedMove]]()) { runs, move in
            let depth = move.destination.pathComponents.count
            if let last = runs.last?.last, last.destination.pathComponents.count == depth {
                runs[runs.count - 1].append(move)
            } else {
                runs.append([move])
            }
        }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> Journal? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Journal.self, from: Data(contentsOf: url))
    }
}

extension Journal {
    /// Where an item at `path` before the action is now, following its own
    /// move and any move of a folder above it. With `undoing`, the reverse.
    public func relocate(_ path: String, undoing: Bool) -> String {
        relocate([path], undoing: undoing)[0]
    }

    /// As above for many paths, reading the record only once.
    public func relocate(_ paths: [String], undoing: Bool) -> [String] {
        // Every entry is recorded with the folders above it under their old
        // names (they are renamed later, being shallower), so entries are
        // looked up by the path in old names.
        let moves = Dictionary(entries.map { entry in
            (Self.clean(undoing ? entry.current : entry.original),
             (to: Self.clean(undoing ? entry.original : entry.current), inPlace: entry.isInPlace))
        }, uniquingKeysWith: { first, _ in first })
        return paths.map { Self.relocate($0, moves: moves, undoing: undoing) }
    }

    /// `/var` and `/private/var` are one place; a path that no longer
    /// exists cannot be resolved on disk, so this is done by its text.
    private static func clean(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let aliased = ["/private/var/", "/private/tmp/", "/private/etc/"].contains { path.hasPrefix($0) }
        return aliased ? String(path.dropFirst("/private".count)) : path
    }

    /// The path is read one component at a time, keeping it both in old names
    /// and in current names.
    private static func relocate(_ path: String, moves: [String: (to: String, inPlace: Bool)], undoing: Bool) -> String {
        var old = ""
        var now = ""
        for component in URL(fileURLWithPath: clean(URL(fileURLWithPath: path))).pathComponents.dropFirst() {
            let move = moves[old + "/" + component]
            let base = undoing ? old : now
            let target = move.map { $0.inPlace ? base + "/" + ($0.to as NSString).lastPathComponent : $0.to }
                ?? base + "/" + component
            if undoing {
                now += "/" + component
                old = target
            } else {
                old += "/" + component
                now = target
            }
        }
        let result = undoing ? old : now
        return result.isEmpty ? "/" : result
    }
}

extension JournalEntry {
    /// A rename stays in its folder; a move to the Trash does not.
    var isInPlace: Bool {
        original.deletingLastPathComponent().standardizedFileURL.path
            == current.deletingLastPathComponent().standardizedFileURL.path
    }
}
