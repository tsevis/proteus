import Foundation
import ProteusCore

/// The rename plan: what each tab proposes, and carrying it out.
extension SearchModel {
    var renameTargets: [RenameStep] { plan.filter(\.isChange) }
    var blockedSteps: [RenameStep] { plan.filter { $0.problem != nil } }

    func step(for item: FoundItem) -> RenameStep? { planByID[item.id] }

    /// The search found this item only by an extension that is being kept.
    func isKeptExtension(_ item: FoundItem) -> Bool {
        mode == .findReplace && keepExtension && searched?.matchesOnlyExtension(of: item) == true
    }

    /// A few "old → new" lines for the confirmation dialog.
    var renameExamples: String {
        renameTargets.prefix(3).map { NameMatcher.finderForm($0.item.name) + " → " + NameMatcher.finderForm($0.newName) }.joined(separator: "\n")
    }

    var planSummary: String {
        var parts = [String(localized: "To rename: \(renameTargets.count)")]
        let numbered = plan.count { $0.numbered && $0.isChange }
        if numbered > 0 { parts.append(String(localized: "numbered to avoid a clash: \(numbered)")) }
        if !blockedSteps.isEmpty { parts.append(String(localized: "blocked: \(blockedSteps.count)")) }
        return parts.joined(separator: " · ")
    }

    /// Works the plan out again once typing pauses, away from the main
    /// thread. A newer change cancels an older one still in progress.
    func replan() {
        planTask?.cancel()
        guard let searched else {
            planTask = nil
            isPlanning = false
            return setPlan([])
        }
        let inputs = PlanInputs(
            mode: mode == .batch ? .batch : .findReplace, items: selectedItems, matcher: searched,
            replacement: replacement, transform: transform, keepExtension: keepExtension, rules: rules,
            numberClashes: numberClashes, restartNumbering: restartNumbering, takenDates: takenDates)
        isPlanning = true
        planTask = Task {
            try? await Task.sleep(for: Self.replanDelay)
            guard !Task.isCancelled,
                  let steps = try? await runDetached({ try PlanBuilder.steps(for: inputs) }),
                  !Task.isCancelled else { return }
            let matches = await Task.detached {
                !inputs.matcher.matchesEverything && inputs.items.allSatisfy { inputs.matcher.matches($0.name) }
            }.value
            guard !Task.isCancelled else { return }
            setPlan(steps)
            selectionMatches = matches
            isPlanning = false
        }
    }

    func rulesChanged() {
        replan()
        loadTakenDatesIfNeeded()
    }

    /// Reads EXIF dates once per search, off the main thread, and only when a
    /// date row asks for them.
    func loadTakenDatesIfNeeded() {
        let needsDates = mode == .batch && rules.contains { $0.kind == .date && $0.dateSource == .taken }
        let missing = items.filter { !$0.isDirectory && !datesTried.contains($0.id) }
        guard needsDates, !missing.isEmpty, !isBusy else { return }
        let mine = generation
        let shown = status
        let reading = String(localized: "Reading photo dates…")
        // Busy while reading, so Rename cannot confirm a plan the dates are about to change.
        isBusy = true
        isReadingDates = true
        status = reading
        datesTask = Task {
            defer {
                isBusy = false
                isReadingDates = false
            }
            do {
                let found = try await runDetached { try PhotoDate.dates(for: missing) }
                guard mine == generation else { return }
                datesTried.formUnion(missing.map(\.id))
                takenDates.merge(found) { $1 }
                // Only take back this task's own message: a rename's report
                // may have been put in front of it meanwhile.
                status = status == reading ? shown : status.replacingOccurrences(of: reading, with: shown)
                replan()
            } catch {
                guard mine == generation else { return }
                status = String(localized: "Stopped reading photo dates: items not read use their creation date.")
            }
        }
    }

    func addRule(after rule: BatchRule? = nil, kind: BatchRule.Kind = .text) {
        let index = rule.flatMap { current in rules.firstIndex { $0.id == current.id } }.map { $0 + 1 } ?? rules.count
        rules.insert(.starter(kind), at: index)
    }

    func removeRule(_ rule: BatchRule) {
        rules.removeAll { $0.id == rule.id }
    }

    func renameSelected() async {
        guard canAct else { return }
        let steps = plan
        await perform({ String(localized: "Renamed: \($0)") }) { FileActions.apply(steps) }
    }
}
