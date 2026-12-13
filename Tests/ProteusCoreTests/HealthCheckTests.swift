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
