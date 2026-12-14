import Foundation
import Testing
@testable import ProteusCore

/// Defects found by the 2026-12 health check. Each test failed before its fix.
@Suite struct HealthCheck {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    private func file(_ name: String) -> FoundItem {
        FoundItem(url: URL(fileURLWithPath: "/tmp/\(name)"), isDirectory: false, depth: 2, fileID: nil)
    }

    // Typing 1e20 or inf into a size filter crashed the app converting to Int64.
    @Test(arguments: ["1e20", "inf", "1e300"])
    func hugeSizesDoNotCrash(text: String) {
        #expect(ScanFilters.bytes(megabytes: text) == Int64.max)
    }

    // `%d` read the number as 32 bits: a start of 3000000000 named the file -1294967296.
    @Test func sequenceNumbersBeyond32Bits() {
        let rule = BatchRule(kind: .sequenceNumber, text: "3000000000", digits: 3)
        #expect(BatchRenamer.name(for: file("a.jpg"), rules: [rule], position: 1) == "3000000001.jpg")
    }

    // Start + position overflowed Int and trapped.
    @Test func sequenceNumberAtIntMaxDoesNotCrash() {
        let rule = BatchRule(kind: .sequenceNumber, text: String(Int.max), digits: 3)
        #expect(BatchRenamer.name(for: file("a.jpg"), rules: [rule], position: 5) == "\(Int.max).jpg")
    }

    // A partly failed undo threw the rest of the record away, so the items it
    // could not restore then could never be restored.
    @Test func partialUndoKeepsWhatItCouldNotRestore() throws {
        try box.make("Pete one.txt")
        try box.make("Pete two.txt")
        let matcher = try NameMatcher(term: "Pete", caseSensitive: false, useRegex: false)
        let proposals = try box.scan("Pete").map { (item: $0, name: matcher.replacing(in: $0.name, with: "Mayor")) }
        let outcome = FileActions.apply(RenamePlanner.plan(proposals, numberClashes: false))
        let newcomer = try box.make("Pete one.txt")
        let first = outcome.journal.undo()
        #expect(first.report.succeeded == 1)
        #expect(first.journal.entries.map(\.original.lastPathComponent) == ["Pete one.txt"])
        try FileManager.default.removeItem(at: newcomer)
        #expect(first.journal.undo().report.succeeded == 1)
        #expect(box.exists("Pete one.txt") && box.exists("Pete two.txt"))
    }
}

/// Names a batch frees as it goes: renumbering 1→2, 2→3, or swapping two names.
@Suite struct ShiftsAndSwaps {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    private func write(_ name: String) throws {
        try Data(name.utf8).write(to: try box.make(name))
    }

    private func content(_ name: String) throws -> String {
        try String(contentsOf: box.root.appendingPathComponent(name), encoding: .utf8)
    }

    private func plan(_ names: [String: String]) throws -> [RenameStep] {
        let proposals = try box.scan("").map { (item: $0, name: names[$0.name] ?? $0.name) }
        return RenamePlanner.plan(proposals, numberClashes: false)
    }

    private var leftovers: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: box.root.path)) ?? []
        return names.filter { $0.hasPrefix(".proteus") }
    }

    // Renumbering was refused: "2.txt already exists", though 2.txt was itself moving to 3.txt.
    @Test func shiftsANumberedSequence() throws {
        try write("1.txt")
        try write("2.txt")
        let steps = try plan(["1.txt": "2.txt", "2.txt": "3.txt"])
        #expect(steps.allSatisfy { $0.problem == nil })
        let outcome = FileActions.apply(steps)
        #expect(outcome.report.failures.isEmpty)
        #expect(try content("2.txt") == "1.txt" && content("3.txt") == "2.txt")
        #expect(outcome.journal.undo().report.failures.isEmpty)
        #expect(try content("1.txt") == "1.txt" && content("2.txt") == "2.txt")
    }

    // A cycle has no free name to start from; one item waits under a temporary name.
    @Test func swapsTwoNamesAndUndoesTheSwap() throws {
        try write("a.txt")
        try write("b.txt")
        let outcome = FileActions.apply(try plan(["a.txt": "b.txt", "b.txt": "a.txt"]))
        #expect(outcome.report.succeeded == 2)
        #expect(try content("a.txt") == "b.txt" && content("b.txt") == "a.txt")
        #expect(outcome.journal.undo().report.succeeded == 2)
        #expect(try content("a.txt") == "a.txt" && content("b.txt") == "b.txt")
        #expect(leftovers.isEmpty)
    }

    // b.txt cannot move (c.txt is taken), so it never frees its name: a.txt
    // must not be promised b.txt either.
    @Test func aBlockedItemFreesNothing() throws {
        try write("a.txt")
        try write("b.txt")
        try write("c.txt")
        let steps = try plan(["a.txt": "b.txt", "b.txt": "c.txt"])
        #expect(steps.first { $0.item.name == "b.txt" }?.problem != nil)
        #expect(steps.first { $0.item.name == "a.txt" }?.problem == .alreadyExists("b.txt"))
    }

    // Blocking a chain one link per plan meant n plans of n disk lookups:
    // seconds of frozen planning on a long renumbering whose end is taken.
    @Test func blocksALongChainInFewPasses() throws {
        let length = 50
        for number in 1...length + 1 { try write("\(number).txt") }
        let items = try box.scan("").filter { $0.name != "\(length + 1).txt" }
        let proposals = items.map { item in
            (item: item, name: "\(Int(item.url.deletingPathExtension().lastPathComponent)! + 1).txt")
        }
        var lookups = 0
        let steps = RenamePlanner.plan(proposals, numberClashes: false) { url in
            lookups += 1
            return FileScanner.fileID(at: url)
        }
        #expect(steps.allSatisfy { $0.problem != nil })
        #expect(lookups <= 4 * length)
    }

    // A hand-picked a.txt must follow its file to b.txt, not stay on the name.
    @Test func followsPickedPathsThroughASwap() throws {
        try write("a.txt")
        try write("b.txt")
        let outcome = FileActions.apply(try plan(["a.txt": "b.txt", "b.txt": "a.txt"]))
        let a = box.root.appendingPathComponent("a.txt").path
        let b = box.root.appendingPathComponent("b.txt").path
        #expect(outcome.journal.relocate(a, undoing: false).hasSuffix("/b.txt"))
        #expect(outcome.journal.relocate(b, undoing: false).hasSuffix("/a.txt"))
    }
}
