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
    /// Where the item is now, if it moved: its destination, or the temporary
    /// name it was stranded under, which the journal records so Undo can
    /// still put it back.
    let location: URL?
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
        let slots = moves.map { (source: slot($0.source), destination: slot($0.destination)) }
        // How many pending moves still sit at each name, and who waits for it.
        var occupied = slots.reduce(into: [String: Int]()) { $0[$1.source, default: 0] += 1 }
        let waiting = Dictionary(grouping: moves.indices.filter { slots[$0].source != slots[$0].destination }) {
            slots[$0].destination
        }
        var current = moves
        var settled = Set<Int>()
        var parked = Set<Int>()
        var results: [MoveResult] = []
        var ready = moves.indices.filter { slots[$0].source == slots[$0].destination || occupied[slots[$0].destination] == nil }

        /// Frees one item's name; whoever waited for it can go once nobody holds it.
        func leave(_ name: String) {
            let left = (occupied[name] ?? 1) - 1
            occupied[name] = left > 0 ? left : nil
            if left <= 0 { ready += (waiting[name] ?? []).filter { !settled.contains($0) } }
        }
        func drain() {
            var next = 0
            while next < ready.count {
                let index = ready[next]
                next += 1
                guard settled.insert(index).inserted else { continue }
                results.append(complete(current[index]))
                if !parked.contains(index) { leave(slots[index].source) }
            }
            ready = []
        }

        drain()
        // Whatever is left waits in a circle: park one item, and the rest follow.
        for index in moves.indices where !settled.contains(index) {
            switch park(current[index]) {
            case .success(let move):
                current[index] = move
                parked.insert(index)
            case .failure(let error):
                settled.insert(index)
                results.append(MoveResult(move: current[index], error: error, location: nil))
            }
            leave(slots[index].source)
            drain()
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
    private static func complete(_ move: PlannedMove) -> MoveResult {
        do {
            if let problem = FileActions.checkUnchanged(move.source, expected: move.fileID) { throw problem }
            try FileActions.move(move.source, to: move.destination, fileID: move.fileID)
            return MoveResult(move: move, error: nil, location: move.destination)
        } catch {
            guard move.source != move.origin else { return MoveResult(move: move, error: error, location: nil) }
            do {
                try FileManager.default.moveItem(at: move.source, to: move.origin)
                return MoveResult(move: move, error: error, location: nil)
            } catch {
                return MoveResult(move: move, error: RenameError.stranded(move.source.lastPathComponent),
                                  location: move.source)
            }
        }
    }
}
