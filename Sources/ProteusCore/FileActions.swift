import Foundation

public struct ActionReport: Sendable {
    public let succeeded: Int
    public let failures: [String]
}

/// What an action did, and how to take it back.
public struct ActionOutcome: Sendable {
    public let report: ActionReport
    public let journal: Journal
}

public enum FileActions {
    /// Renames by find and replace: a shortcut through the planner, used by tests and scripts.
    public static func rename(_ items: [FoundItem], matcher: NameMatcher, replacement: String) -> ActionReport {
        let proposals = items.map { (item: $0, name: matcher.replacing(in: $0.name, with: replacement)) }
        let steps = RenamePlanner.plan(proposals, numberClashes: false)
        let blocked = steps.compactMap { step in step.problem.map { "\(step.item.name): \($0.localizedDescription)" } }
        let outcome = apply(steps)
        return ActionReport(succeeded: outcome.report.succeeded, failures: blocked + outcome.report.failures)
    }

    /// Carries out the changing steps of a plan, one depth at a time and
    /// deepest first, so renaming a folder never invalidates the paths of
    /// selected items inside it. Within a depth, items that trade names (a
    /// shift or a swap) are ordered by `MoveSet`. Every check is made again
    /// against the disk as it is now.
    public static func apply(_ steps: [RenameStep]) -> ActionOutcome {
        let changes = steps.filter(\.isChange)
        let invalid = changes.compactMap { step in
            RenamePlanner.validate(step.newName, replacing: step.item.name).map { "\(step.item.name): \($0.localizedDescription)" }
        }
        let moves = changes.enumerated()
            .filter { RenamePlanner.validate($0.element.newName, replacing: $0.element.item.name) == nil }
            .map { index, step in
                PlannedMove(source: step.item.url,
                            destination: step.item.url.deletingLastPathComponent().appendingPathComponent(step.newName),
                            fileID: step.item.fileID, tag: index)
            }
        let levels = Dictionary(grouping: moves) { $0.source.pathComponents.count }.sorted { $0.key > $1.key }
        let results = levels.flatMap { MoveSet.perform($0.value) }
        // Stranded items are recorded too, at their temporary name, so Undo
        // can put them back.
        let entries = results.compactMap { result -> JournalEntry? in
            guard let location = result.location, let fileID = result.move.fileID else { return nil }
            return JournalEntry(original: result.move.origin, current: location, fileID: fileID)
        }
        let failures = invalid + results.compactMap { result in
            result.error.map { "\(result.move.label): \($0.localizedDescription)" }
        }
        return ActionOutcome(report: ActionReport(succeeded: results.count { $0.error == nil }, failures: failures),
                             journal: Journal(kind: .rename, entries: entries))
    }

    /// Moves without ever replacing anything. The volume may treat the new
    /// name as the same file (a case-only or accent-normalisation change);
    /// anything else already there is a clash.
    static func move(_ source: URL, to destination: URL, fileID: FileFingerprint?) throws {
        let occupant = FileScanner.fileID(at: destination)
        // Without an identifier only the name can tell: same place, new case.
        let sameFile = occupant.map { $0 == fileID && ($0.isCertain || MoveSet.slot(source) == MoveSet.slot(destination)) } ?? false
        if occupant != nil, !sameFile { throw RenameError.alreadyExists(destination.lastPathComponent) }
        if sameFile {
            try moveViaTemporaryName(source, to: destination)
        } else {
            try FileManager.default.moveItem(at: source, to: destination)
        }
    }

    /// Refuses to act when the item has gone, or something else now sits at its path.
    static func checkUnchanged(_ url: URL, expected: FileFingerprint?) -> RenameError? {
        guard let current = FileScanner.fileID(at: url) else {
            return FileScanner.isTooLong(url) ? .pathTooLong : .vanished
        }
        if let expected, current != expected { return .replaced }
        return nil
    }

    /// Case-insensitive volumes need a detour through a temporary name. If the
    /// second step fails, the item is put back under its original name.
    private static func moveViaTemporaryName(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let temp = source.deletingLastPathComponent()
            .appendingPathComponent(".proteus-renaming-\(UUID().uuidString)")
        try fm.moveItem(at: source, to: temp)
        do {
            try fm.moveItem(at: temp, to: destination)
        } catch {
            try? fm.moveItem(at: temp, to: source)
            throw error
        }
    }

    /// Items inside another selected folder: they go to the Trash with it.
    /// Looks each item's ancestors up in a set, so the cost grows with the
    /// depth of the tree, not with the number of folders times items.
    public static func coveredByFolder(_ items: [FoundItem]) -> Set<String> {
        let folders = Set(items.filter(\.isDirectory).map(\.url.path))
        func isCovered(_ item: FoundItem) -> Bool {
            var parent = (item.url.path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if folders.contains(parent) { return true }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return false
        }
        return Set(items.filter(isCovered).map(\.id))
    }

    /// Moves items to the Trash (recoverable). Items inside another selected
    /// folder are skipped, since they go to the Trash with that folder.
    public static func trash(_ items: [FoundItem]) -> ActionOutcome {
        let covered = coveredByFolder(items)
        var succeeded = 0
        var failures: [String] = []
        var entries: [JournalEntry] = []
        for item in items where !covered.contains(item.id) {
            if let problem = checkUnchanged(item.url, expected: item.fileID) {
                failures.append("\(item.name): \(problem.localizedDescription)")
                continue
            }
            do {
                var inTrash: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &inTrash)
                succeeded += 1
                if let inTrash = inTrash as URL?, let fileID = item.fileID {
                    entries.append(JournalEntry(original: item.url, current: inTrash, fileID: fileID))
                }
            } catch {
                failures.append("\(item.name): \(error.localizedDescription)")
            }
        }
        return ActionOutcome(report: ActionReport(succeeded: succeeded, failures: failures),
                             journal: Journal(kind: .trash, entries: entries))
    }
}
