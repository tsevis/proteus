import Foundation

/// One item to move: from where it is to where it should be.
struct PlannedMove: Sendable {
    /// Where the item is now (a temporary name once it has been parked).
    let source: URL
    let destination: URL
    let fileID: FileFingerprint?
    /// Where the item was before this set of moves began, for the journal and
    /// for putting it back if its last step fails.
    let origin: URL
    /// The caller's index for this move, so results can be matched up.
    let tag: Int

    init(source: URL, destination: URL, fileID: FileFingerprint?, tag: Int) {
        self.init(source: source, destination: destination, fileID: fileID, origin: source, tag: tag)
    }

    private init(source: URL, destination: URL, fileID: FileFingerprint?, origin: URL, tag: Int) {
        self.source = source
        self.destination = destination
        self.fileID = fileID
        self.origin = origin
        self.tag = tag
    }

    func parked(at temporary: URL) -> PlannedMove {
        PlannedMove(source: temporary, destination: destination, fileID: fileID, origin: origin, tag: tag)
    }

    var label: String { origin.lastPathComponent }
}

struct MoveResult: Sendable {
    let move: PlannedMove
    let error: Error?
}

/// Carries out moves whose destinations may be one another's sources.
///
/// A move waits while its destination is still the source of another pending
/// move, so a shift (1→2, 2→3) runs from the far end. When every pending move
/// waits on another (a swap, a↔b), one item is parked under a temporary name
/// to break the cycle. Nothing is ever overwritten: each move is checked
/// against the disk as it is made.
enum MoveSet {
    static func perform(_ moves: [PlannedMove]) -> [MoveResult] {
        var pending = moves
        var results: [MoveResult] = []
        while !pending.isEmpty {
            let sources = Set(pending.map { slot($0.source) })
            let ready = pending.filter { slot($0.destination) == slot($0.source) || !sources.contains(slot($0.destination)) }
            guard !ready.isEmpty else {
                let first = pending.removeFirst()
                switch park(first) {
                case .success(let parked): pending.append(parked)
                case .failure(let error): results.append(MoveResult(move: first, error: error))
                }
                continue
            }
            let readyTags = Set(ready.map(\.tag))
            pending.removeAll { readyTags.contains($0.tag) }
            results += ready.map { MoveResult(move: $0, error: complete($0)) }
        }
        return results
    }

    /// Where a name sits in its folder, as the volume sees it: ignoring case
    /// and Unicode normalisation.
    static func slot(_ url: URL) -> String {
        url.deletingLastPathComponent().standardizedFileURL.path + "/"
            + url.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func park(_ move: PlannedMove) -> Result<PlannedMove, Error> {
        if let problem = FileActions.checkUnchanged(move.source, expected: move.fileID) { return .failure(problem) }
        let temporary = move.source.deletingLastPathComponent()
            .appendingPathComponent(".proteus-renaming-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: move.source, to: temporary)
            return .success(move.parked(at: temporary))
        } catch {
            return .failure(error)
        }
    }

    /// Makes one move. A parked item whose last step fails goes back to
    /// where it started, never staying under its temporary name.
    private static func complete(_ move: PlannedMove) -> Error? {
        do {
            if let problem = FileActions.checkUnchanged(move.source, expected: move.fileID) { throw problem }
            try FileActions.move(move.source, to: move.destination, fileID: move.fileID)
            return nil
        } catch {
            guard move.source != move.origin else { return error }
            do {
                try FileManager.default.moveItem(at: move.source, to: move.origin)
                return error
            } catch {
                return RenameError.stranded(move.source.lastPathComponent)
            }
        }
    }
}
