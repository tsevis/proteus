import Foundation

/// What renaming one item will do, worked out before anything is touched.
public struct RenameStep: Sendable, Identifiable, Hashable {
    public let item: FoundItem
    /// The name the item will get, including any number added to avoid a clash.
    public let newName: String
    /// Why it will not be renamed, if it will not.
    public let problem: RenameError?
    /// True when " 2", " 3"… was added so two items would not share a name.
    public let numbered: Bool

    public var id: String { item.id }
    public var isChange: Bool { problem == nil && newName != item.name }
}

/// Turns proposed names into a plan the table can show and the rename can follow.
///
/// Pure apart from looking up what already sits at each destination, so it can
/// run on every keystroke. Every name it reports is the name the item will
/// actually get; every item it will not rename says why.
public enum RenamePlanner {
    public static let maxNameBytes = 255

    public static func plan(_ proposals: [(item: FoundItem, name: String)], numberClashes: Bool,
                            occupant: (URL) -> FileFingerprint? = FileScanner.fileID) -> [RenameStep] {
        // A name another item in the batch is leaving is free to take: that
        // is what renumbering (1→2, 2→3) and swapping two names need.
        // An item that turns out blocked stays where it is and frees nothing,
        // so the plan is worked out again without it until nothing changes.
        var vacating = Set(proposals.filter { slotKey($0.item, $0.name) != slotKey($0.item, $0.item.name) }
            .map { slotKey($0.item, $0.item.name) })
        while true {
            let steps = planOnce(proposals, numberClashes: numberClashes, occupant: occupant, vacating: vacating)
            let stillVacating = vacating.subtracting(staysPut(steps, vacating: vacating))
            // A cancelled plan is thrown away by its caller; stop early.
            if stillVacating == vacating || Task.isCancelled { return steps }
            vacating = stillVacating
        }
    }

    /// The names in `vacating` that will not be freed after all: those of
    /// blocked items, and, following the chain in one pass, those of every
    /// item that was counting on a name one of them keeps (1→2, 2→3, 3→4
    /// with 4 taken blocks the whole chain, not one link per plan).
    private static func staysPut(_ steps: [RenameStep], vacating: Set<String>) -> Set<String> {
        let takers = Dictionary(steps.filter(\.isChange).map { (slotKey($0.item, $0.newName), slotKey($0.item, $0.item.name)) },
                                uniquingKeysWith: { first, _ in first })
        var kept = Set(steps.filter { !$0.isChange }.map { slotKey($0.item, $0.item.name) }).intersection(vacating)
        var queue = Array(kept)
        while let slot = queue.popLast() {
            guard let taker = takers[slot], vacating.contains(taker), !kept.contains(taker) else { continue }
            kept.insert(taker)
            queue.append(taker)
        }
        return kept
    }

    /// Names are compared ignoring case and normalisation: on a standard Mac
    /// volume `Pete.txt` and `pete.txt` are the same file.
    static func slotKey(_ item: FoundItem, _ name: String) -> String {
        item.url.deletingLastPathComponent().path + "/" + name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func planOnce(_ proposals: [(item: FoundItem, name: String)], numberClashes: Bool,
                                 occupant: (URL) -> FileFingerprint?, vacating: Set<String>) -> [RenameStep] {
        let key = slotKey
        var claimed = Set<String>()
        var steps = [RenameStep?](repeating: nil, count: proposals.count)

        // Items that keep their name (or change only its case) hold it first,
        // so nothing else in the batch is promised that name.
        for (index, proposal) in proposals.enumerated() where key(proposal.item, proposal.name) == key(proposal.item, proposal.item.name) {
            claimed.insert(key(proposal.item, proposal.item.name))
            let problem = proposal.name == proposal.item.name ? nil : validate(proposal.name, replacing: proposal.item.name)
            steps[index] = RenameStep(item: proposal.item, newName: proposal.name, problem: problem, numbered: false)
        }

        for (index, proposal) in proposals.enumerated() where steps[index] == nil {
            let item = proposal.item
            if let problem = validate(proposal.name, replacing: item.name) {
                steps[index] = RenameStep(item: item, newName: proposal.name, problem: problem, numbered: false)
                continue
            }
            func isTaken(_ name: String) -> Bool {
                if claimed.contains(key(item, name)) { return true }
                if vacating.contains(key(item, name)) { return false }
                let found = occupant(item.url.deletingLastPathComponent().appendingPathComponent(name))
                guard let found else { return false }
                return !(found.isCertain && found == item.fileID)
            }
            var name = proposal.name
            var numbered = false
            if isTaken(name) {
                guard numberClashes, let free = firstFreeName(after: name, item: item, isTaken: isTaken) else {
                    let problem: RenameError = claimed.contains(key(item, name)) ? .duplicateInBatch(name) : .alreadyExists(name)
                    steps[index] = RenameStep(item: item, newName: name, problem: problem, numbered: false)
                    continue
                }
                name = free
                numbered = true
            }
            claimed.insert(key(item, name))
            steps[index] = RenameStep(item: item, newName: name, problem: nil, numbered: numbered)
        }
        return steps.compactMap { $0 }
    }

    static func firstFreeName(after name: String, item: FoundItem, isTaken: (String) -> Bool) -> String? {
        let parts = NameParts(name, isDirectory: item.isDirectory)
        for counter in 2...10_000 {
            let candidate = NameParts.join("\(parts.stem) \(counter)", parts.ext)
            if candidate.utf8.count > maxNameBytes { return nil }
            if !isTaken(candidate) { return candidate }
        }
        return nil
    }

    static func validate(_ newName: String, replacing oldName: String) -> RenameError? {
        // A colon on disk is a slash in Finder. A name may keep the ones it
        // has; a rename never adds one.
        func colons(_ name: String) -> Int { name.count { $0 == ":" } }
        if newName.isEmpty || newName.contains("/") || colons(newName) > colons(oldName) || newName == "." || newName == ".." {
            return .invalidName(newName)
        }
        if newName.utf8.count > maxNameBytes { return .tooLong }
        if newName.hasPrefix("."), !oldName.hasPrefix(".") { return .wouldHide(newName) }
        return nil
    }
}

public enum RenameError: LocalizedError, Sendable, Hashable {
    case invalidName(String)
    case alreadyExists(String)
    case duplicateInBatch(String)
    case wouldHide(String)
    case tooLong
    case pathTooLong
    case vanished
    case replaced
    /// Parked under a temporary name to break a swap, and neither its new
    /// name nor its old one could be taken back.
    case stranded(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name): return String(localized: "Invalid new name “\(NameMatcher.finderForm(name))”")
        case .alreadyExists(let name): return String(localized: "“\(NameMatcher.finderForm(name))” already exists in the same folder")
        case .duplicateInBatch(let name): return String(localized: "Another selected item would also be named “\(NameMatcher.finderForm(name))”")
        case .wouldHide(let name): return String(localized: "“\(NameMatcher.finderForm(name))” starts with a dot and would become hidden")
        case .tooLong: return String(localized: "The new name is too long")
        case .pathTooLong: return String(localized: "Its folder path is too long for macOS. Shorten the folders above it first")
        case .vanished: return String(localized: "No longer there: moved or deleted since the search")
        case .replaced: return String(localized: "Something else is now in its place. Search again")
        case .stranded(let name): return String(localized: "Could not finish the rename: left as “\(name)” in the same folder")
        }
    }
}
