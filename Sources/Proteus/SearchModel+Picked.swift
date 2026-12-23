import AppKit
import Foundation
import ProteusCore

/// Files and folders added by hand, for renaming without a search.
extension SearchModel {
    var hasPicked: Bool { !pickedItems.isEmpty }

    func chooseItems() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = String(localized: "Add")
        if panel.runModal() == .OK { addItems(panel.urls) }
    }

    /// Adds files and folders, and with `addContents` what is inside the
    /// folders, as the Files, Folders, Hidden and filter settings allow.
    func addItems(_ urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        let options = scanOptions
        let withContents = addContents
        isBusy = true
        isAdding = true
        status = String(localized: "Adding…")
        addTask = Task {
            do {
                let added = try await runDetached { try FileScanner.added(urls, withContents: withContents, options: options) }
                finishAdding()
                show(added)
            } catch is CancellationError {
                finishAdding()
                status = String(localized: "Adding stopped. Nothing was added.")
            } catch {
                finishAdding()
                status = String(localized: "Could not add: \(error.localizedDescription)")
            }
        }
    }

    private func finishAdding() {
        isBusy = false
        isAdding = false
    }

    private func show(_ added: AddedItems) {
        let known = Set(pickedItems.map(\.id))
        let fresh = added.items.filter { !known.contains($0.id) }
        pickedItems += fresh
        removedPaths.subtract(fresh.map(\.id))
        mergePicked()
        replan()
        addNotes = SkippedPlace.notes(added.skipped)
        failures = added.refused.map { String(localized: "\($0): inside a package or a protected folder, not added") }
        status = String(localized: "Added: \(fresh.count)")
        loadTakenDatesIfNeeded()
    }

    /// Puts the hand-picked items into the list, checked, beside any search
    /// results.
    func mergePicked() {
        guard hasPicked else { return }
        // Set before the selection changes, since that rebuilds the plan.
        if searched == nil { searched = typedMatcher() }
        let known = Set(items.map(\.id))
        let fresh = pickedItems.filter { !known.contains($0.id) }
        items += fresh
        selection.formUnion(Set(fresh.map(\.id)).subtracting(uncheckedPicked))
    }

    /// Notes which hand-picked items on screen are unchecked, before the list is rebuilt.
    func rememberUnchecked() {
        let shown = Set(items.map(\.id))
        uncheckedPicked = Set(pickedItems.map(\.id).filter { shown.contains($0) ? !selection.contains($0) : uncheckedPicked.contains($0) })
    }

    /// Reads the hand-picked and removed items again where `journal` left
    /// them. Those gone from the disk are dropped.
    func followMoves(_ journal: Journal, undoing: Bool) async {
        let picked = pickedItems.map(\.id)
        let removed = Array(removedPaths)
        rememberUnchecked()
        let unchecked = Array(uncheckedPicked)
        let now = await Task.detached {
            let urls = journal.relocate(picked, undoing: undoing).map { URL(fileURLWithPath: $0) }
            return (picked: FileScanner.items(for: urls).items, removed: Set(journal.relocate(removed, undoing: undoing)),
                    unchecked: Set(journal.relocate(unchecked, undoing: undoing)))
        }.value
        pickedItems = now.picked
        removedPaths = now.removed
        uncheckedPicked = now.unchecked
        // The list still shows the old names; the refresh that follows rebuilds it.
        items = []
        selection = []
    }

    func makeMatcher() throws -> NameMatcher {
        try NameMatcher(term: term, caseSensitive: caseSensitive, useRegex: useRegex, ignoresVariants: !exactCharacters)
    }

    /// Hand-picked items need no search, so the name field applies to them
    /// as it is typed. An unfinished regex falls back to matching nothing in
    /// particular, which leaves every name unchanged.
    func typedMatcher() -> NameMatcher { (try? makeMatcher()) ?? .everything }

    /// Takes items out of the list without touching them on disk.
    func removeFromList(_ ids: Set<String>) {
        guard !isBusy, !ids.isEmpty else { return }
        removedPaths.formUnion(ids)
        pickedItems.removeAll { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        highlighted.subtract(ids)
        selection.subtract(ids)
        replan()
        status = String(localized: "Removed from the list: \(ids.count) (files unchanged)")
    }

    func clearList() {
        removedPaths = []
        pickedItems = []
        uncheckedPicked = []
        searchNotes = []
        addNotes = []
        failures = []
        searched = nil
        items = []
        selection = []
        status = String(localized: "Choose a folder and type what you are looking for.")
    }

    /// After an action: search the folder again, or just reload the hand-picked list.
    func refresh() async {
        if folder != nil {
            // Through the stored task, so Stop reaches this search too.
            startSearch()
            await searchTask?.value
            return
        }
        searched = nil
        items = []
        selection = []
        mergePicked()
        replan()
        status = ""
    }
}
