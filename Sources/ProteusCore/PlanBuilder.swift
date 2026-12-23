import Foundation

/// Everything a rename plan depends on, copied out of the window so the plan
/// can be worked out away from the main thread.
public struct PlanInputs: Sendable {
    public enum Mode: Sendable { case findReplace, batch }

    public let mode: Mode
    /// The checked items, in table order.
    public let items: [FoundItem]
    public let matcher: NameMatcher
    public let replacement: String
    public let transform: NameTransform
    public let keepExtension: Bool
    public let rules: [BatchRule]
    public let numberClashes: Bool
    public let restartNumbering: Bool
    public let takenDates: [String: Date]

    public init(mode: Mode, items: [FoundItem], matcher: NameMatcher, replacement: String,
                transform: NameTransform, keepExtension: Bool, rules: [BatchRule],
                numberClashes: Bool, restartNumbering: Bool, takenDates: [String: Date]) {
        self.mode = mode
        self.items = items
        self.matcher = matcher
        self.replacement = replacement
        self.transform = transform
        self.keepExtension = keepExtension
        self.rules = rules
        self.numberClashes = numberClashes
        self.restartNumbering = restartNumbering
        self.takenDates = takenDates
    }
}

public enum PlanBuilder {
    /// The plan for `inputs`: what each tab proposes, then checked against the
    /// disk. Stops with `CancellationError` when newer inputs replace these.
    public static func steps(for inputs: PlanInputs) throws -> [RenameStep] {
        let names: [String]
        switch inputs.mode {
        case .findReplace:
            names = inputs.items.map {
                inputs.matcher.proposedName(for: $0, replacement: inputs.replacement,
                                            keepExtension: inputs.keepExtension, transform: inputs.transform)
            }
        case .batch:
            names = BatchRenamer.names(for: inputs.items, rules: inputs.rules,
                                       restartPerFolder: inputs.restartNumbering, taken: inputs.takenDates,
                                       ignoresVariants: inputs.matcher.ignoresVariants)
        }
        try Task.checkCancellation()
        let proposals = zip(inputs.items, names).map { (item: $0, name: $1) }
        let steps = RenamePlanner.plan(proposals, numberClashes: inputs.mode == .batch && inputs.numberClashes)
        try Task.checkCancellation()
        return steps
    }
}
