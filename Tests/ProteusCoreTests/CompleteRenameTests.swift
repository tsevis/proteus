import Foundation
import Testing
@testable import ProteusCore

/// Items that used to be missed, or blocked, without a word. Each test failed before its fix.
@Suite struct NothingMissed {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    private func survey(_ term: String = "") throws -> ScanResult {
        try FileScanner.survey(root: box.root, matcher: NameMatcher(term: term, caseSensitive: false, useRegex: false),
                               options: ScanOptions(includeFiles: true, includeFolders: true, includeHidden: false))
    }

    // Only the folder itself was added, never the files inside it.
    @Test func anAddedFolderBringsItsContents() throws {
        let outer = try box.make("Outer", folder: true)
        try box.make("Outer/Inner/deep.txt")
        let options = ScanOptions(includeFiles: true, includeFolders: true, includeHidden: false)
        // The inner folder is dropped too, and must not be listed twice.
        let added = try FileScanner.added([outer, outer.appendingPathComponent("Inner")], withContents: true, options: options)
        #expect(added.items.map(\.name).sorted() == ["Inner", "Outer", "deep.txt"])
        let alone = try FileScanner.added([outer], withContents: false, options: options)
        #expect(alone.items.map(\.name) == ["Outer"])
    }

    // `/tmp` and `/private/tmp` gave one file two entries, and a crash after renaming.
    @Test func listsAFileUnderOnePathOnly() throws {
        let folder = URL(fileURLWithPath: "/private/tmp/proteus-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.txt")
        try Data().write(to: file)
        let options = ScanOptions(includeFiles: true, includeFolders: false, includeHidden: false)
        let walked = try FileScanner.scan(root: folder, matcher: .everything, options: options)
        #expect(walked.map(\.id) == FileScanner.items(for: [file]).items.map(\.id))
    }

    @Test func reportsAnAddedLinkItDoesNotOpen() throws {
        let real = try box.make("real", folder: true)
        let link = box.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let options = ScanOptions(includeFiles: true, includeFolders: true, includeHidden: false)
        #expect(try FileScanner.added([link], withContents: true, options: options).skipped.map(\.reason) == [.link])
    }

    @Test func searchesThroughALinkToAFolder() throws {
        try box.make("real/Pete.txt")
        let link = box.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: box.root.appendingPathComponent("real"))
        let matcher = try NameMatcher(term: "Pete", caseSensitive: false, useRegex: false)
        let found = try FileScanner.scan(root: link, matcher: matcher,
                                         options: ScanOptions(includeFiles: true, includeFolders: true, includeHidden: false))
        #expect(found.map(\.name) == ["Pete.txt"])
    }

    @Test func reportsWhatItCouldNotLookInside() throws {
        let locked = try box.make("locked", folder: true)
        try box.make("locked/Pete.txt")
        try box.make("Lib.bundle/Pete.txt")
        try box.make("real/a.txt")
        try FileManager.default.createSymbolicLink(at: box.root.appendingPathComponent("link"),
                                                   withDestinationURL: box.root.appendingPathComponent("real"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let skipped = try survey("Pete").skipped
        #expect(Set(skipped.map { "\($0.name) \($0.reason)" }) == ["locked unreadable", "Lib.bundle package", "link link"])
    }

    // Folders below the system's path limit were dropped from the search in silence.
    @Test func reportsFoldersTooDeepToReach() throws {
        let start = FileManager.default.currentDirectoryPath
        defer { _ = chdir(start) }
        try #require(chdir(box.root.path) == 0)
        for _ in 0..<8 {
            let name = String(repeating: "d", count: 200)
            try #require(mkdir(name, 0o755) == 0 && chdir(name) == 0)
        }
        #expect(try survey().skipped.contains { $0.reason == .tooDeep })
    }

    // macOS counts an accent apart from its letter, so a Greek path is longer
    // than it looks; it was reported as deleted instead of too long.
    @Test func countsAccentsInAPathThatIsTooLong() throws {
        // Encoded by hand: a search yields composed names, `fileURLWithPath` does not.
        let url = try #require(URL(string: "file:///" + String(repeating: "%CE%AC", count: 300)))
        #expect(url.path.utf8.count < Int(PATH_MAX))
        #expect(FileActions.checkUnchanged(url, expected: nil) == .pathTooLong)
    }

    // Quadratic before: each move compared every other pending move again.
    @Test func shiftsALongSequenceQuickly() throws {
        for number in 1...600 { try box.make(String(format: "%05d.txt", number)) }
        let steps = RenamePlanner.plan(try box.scan("").enumerated().map {
            (item: $1, name: String(format: "%05d.txt", $0 + 2))
        }, numberClashes: false)
        let clock = ContinuousClock()
        var renamed = 0
        let elapsed = clock.measure { renamed = FileActions.apply(steps).report.succeeded }
        #expect(renamed == 600)
        #expect(elapsed < .seconds(4))
    }
}

@Suite struct LookAlikeNames {
    @Test(arguments: [
        ("αρχειο", "Αρχείο 1.txt"),
        ("αρχειο", "Αρχείο 1.txt".decomposedStringWithCanonicalMapping),
        ("αρχείο", "ΑΡΧΕΙΟ 1.txt"),
        ("τίτλος", "ΤΙΤΛΟΣ 1.txt"),
        ("my file", "my\u{A0}file 1.txt"),
        ("my file", "My\u{202F}File 1.txt"),
    ])
    func ignoresAccentsAndKindsOfSpace(term: String, name: String) throws {
        let loose = try NameMatcher(term: term, caseSensitive: false, useRegex: false, ignoresVariants: true)
        #expect(loose.matches(name))
        #expect(loose.replacing(in: name, with: "x") == "x 1.txt")
        let shown = loose.displayed(name)
        #expect(loose.ranges(in: shown).map { shown[$0].count } == [term.count])
    }

    // Ignoring accents both ways turned "Hund Müller" into "Huend Mueller".
    @Test(arguments: [
        ("ü", "ue", "Hund Müller", "Hund Mueller"),
        ("é", "e", "Elena café", "Elena cafe"),
        ("и", "x", "Чорний", "Чорнxй"),
        ("👍", "X", "👍🏽a", "👍🏽a"),
    ])
    func leavesOtherLettersAlone(term: String, replacement: String, name: String, expected: String) throws {
        let loose = try NameMatcher(term: term, caseSensitive: false, useRegex: false, ignoresVariants: true)
        #expect(loose.replacing(in: name, with: replacement) == expected)
    }

    // A batch row must find what the search found.
    @Test func batchReplaceFollowsTheSearch() throws {
        let item = FoundItem(url: URL(fileURLWithPath: "/x/Αρχείο.txt"), isDirectory: false, depth: 2, fileID: nil)
        let rules = [BatchRule(kind: .currentName), BatchRule(kind: .replace, text: "αρχειο", replacement: "file")]
        #expect(BatchRenamer.names(for: [item], rules: rules, restartPerFolder: false, taken: [:],
                                   ignoresVariants: true) == ["file.txt"])
    }
}

/// Finder's "/" is ":" on disk.
@Suite struct SlashInNames {
    private func proposed(_ name: String, _ term: String, _ replacement: String) throws -> RenameStep {
        let item = FoundItem(url: URL(fileURLWithPath: "/nowhere/\(name)"), isDirectory: false, depth: 2, fileID: nil)
        let matcher = try NameMatcher(term: term, caseSensitive: false, useRegex: false)
        let new = matcher.proposedName(for: item, replacement: replacement, keepExtension: true, transform: .none)
        return try #require(RenamePlanner.plan([(item: item, name: new)], numberClashes: false).first)
    }

    @Test func keepsASlashTheNameAlreadyHad() throws {
        let step = try proposed("12:3 Pete.txt", "Pete", "Mayor")
        #expect(step.problem == nil)
        #expect(step.newName == "12:3 Mayor.txt")
    }

    @Test func aBatchRenameKeepsItToo() {
        let item = FoundItem(url: URL(fileURLWithPath: "/x/12:3.txt"), isDirectory: false, depth: 2, fileID: nil)
        let rules = [BatchRule(kind: .currentName), BatchRule(kind: .text, text: " a/b")]
        #expect(BatchRenamer.name(for: item, rules: rules, position: 0) == "12:3 a-b.txt")
    }

    @Test func findsTheSlashAsFinderShowsIt() throws {
        #expect(try proposed("12:3 Pete.txt", "12/3", "12-3").newName == "12-3 Pete.txt")
    }
}

/// exFAT and FAT give an empty file no identifier, so it was reported as gone.
@Suite struct DisksWithoutIdentifiers {
    private func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments + ["-quiet"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    @Test func renamesAndRestoresEmptyFilesOnExFAT() throws {
        let box = try Sandbox()
        let image = box.root.appendingPathComponent("disk.dmg").path
        let disk = try box.make("disk", folder: true)
        try hdiutil("create", "-size", "10m", "-fs", "ExFAT", "-volname", "PROTEUSTEST", image)
        try hdiutil("attach", image, "-nobrowse", "-mountpoint", disk.path)
        defer { try? hdiutil("detach", disk.path, "-force") }
        try box.make("disk/Pete/Pete.txt")
        let matcher = try NameMatcher(term: "Pete", caseSensitive: false, useRegex: false)
        let items = try FileScanner.scan(root: disk, matcher: matcher,
                                         options: ScanOptions(includeFiles: true, includeFolders: true, includeHidden: false))
        let steps = RenamePlanner.plan(items.map { (item: $0, name: matcher.replacing(in: $0.name, with: "Mayor")) },
                                       numberClashes: false)
        let outcome = FileActions.apply(steps)
        #expect(outcome.report.failures.isEmpty)
        #expect(box.exists("disk/Mayor/Mayor.txt"))
        #expect(outcome.journal.undo().report.failures.isEmpty)
        #expect(box.exists("disk/Pete/Pete.txt"))
    }

    // Without an identifier, two files made at the same moment look alike:
    // the name is taken all the same.
    @Test func aLookAlikeFileStillHoldsItsName() {
        let stamp = FileFingerprint(inode: nil, created: Date(timeIntervalSince1970: 0))
        let item = FoundItem(url: URL(fileURLWithPath: "/x/a.txt"), isDirectory: false, depth: 2, fileID: stamp)
        let steps = RenamePlanner.plan([(item: item, name: "b.txt")], numberClashes: false) { _ in stamp }
        #expect(steps.first?.problem == .alreadyExists("b.txt"))
    }
}

@Suite struct SpotlightQueries {
    @MainActor private func count(_ matcher: NameMatcher) async -> Int {
        let query = NSMetadataQuery()
        query.searchScopes = [URL(fileURLWithPath: "/System/Applications")]
        query.predicate = matcher.indexPredicate
        let finished = NotificationCenter.default.notifications(named: .NSMetadataQueryDidFinishGathering)
        guard query.start() else { return 0 }
        let mine = ObjectIdentifier(query)
        for await note in finished where note.object.map({ ObjectIdentifier($0 as AnyObject) }) == mine { break }
        query.stop()
        return query.resultCount
    }

    // The index answers a bare "*" with nothing, so an empty search and every
    // regex found no items at all. Asks the real index: it cannot find fewer
    // items without a term than with one.
    @Test(.timeLimit(.minutes(1)), arguments: [("", false), ("a.+p", true)])
    func aSearchWithoutAPlainTermAsksForEverything(term: String, isRegex: Bool) async throws {
        let wide = await count(try NameMatcher(term: term, caseSensitive: false, useRegex: isRegex))
        let narrow = await count(try NameMatcher(term: "app", caseSensitive: false, useRegex: false))
        #expect(wide >= narrow)
    }
}

@Suite struct EmptyRegex {
    // The regex engine refuses an empty pattern, so an empty field with Regex
    // on showed an error where the same field without it lists everything.
    @Test func anEmptyRegexListsEverythingAndChangesNothing() throws {
        let matcher = try NameMatcher(term: "", caseSensitive: false, useRegex: true)
        #expect(matcher.matches("Αρχείο 1.txt"))
        #expect(matcher.replacing(in: "Αρχείο 1.txt", with: "x") == "Αρχείο 1.txt")
        #expect(throws: (any Error).self) { try NameMatcher(term: "(", caseSensitive: false, useRegex: true) }
    }
}

@Suite struct LeftoverSpace {
    // Deleting a word at either end of a name left behind the space that had
    // set it apart: "Αρχείο 1.txt" became " 1.txt", which looks right in a list.
    @Test(arguments: [
        ("Αρχείο 1.txt", "", "1.txt"), ("1 Αρχείο.txt", "", "1.txt"), ("Αρχείο\u{00A0}1.txt", "", "1.txt"),
        // Between two words one space stays, not two.
        ("Α Αρχείο Β.txt", "", "Α Β.txt"), ("Α Αρχείο αρχείο Β.txt", "", "Α Β.txt"), ("Α Αρχείο\u{00A0}Β.txt", "", "Α Β.txt"),
        // The same for dashes and underscores, with spaces around them or not.
        ("Α_Αρχείο_Β.txt", "", "Α_Β.txt"), ("Α-Αρχείο-Αρχείο-Β.txt", "", "Α-Β.txt"), ("Α – Αρχείο – Β.txt", "", "Α – Β.txt"),
        ("Α - Αρχείο Β.txt", "", "Α - Β.txt"), ("Α_Αρχείο-Β.txt", "", "Α_-Β.txt"), ("Α__Β_Αρχείο_Γ.txt", "", "Α__Β_Γ.txt"),
        // Nor does one stay at an end the word was cut from, unless it was there.
        ("Αρχείο_1.txt", "", "1.txt"), ("1 – Αρχείο.txt", "", "1.txt"), ("Αρχείο-1-Αρχείο.txt", "", "1.txt"),
        ("Α—Αρχείο—Β.txt", "", "Α—Β.txt"), ("Αρχείο — 1.txt", "", "1.txt"),
        ("_1-Αρχείο.txt", "", "_1.txt"), ("Αρχείο 1_.txt", "", "1_.txt"),
        // Double spaces elsewhere are not this deletion's to change.
        ("Α  Β Αρχείο Γ.txt", "", "Α  Β Γ.txt"), ("Α-Αρχείο Β.txt", "", "Α- Β.txt"),
        // Spaces the name already had at that end, or that were typed, stay.
        (" 1 Αρχείο.txt", "", " 1.txt"), ("Αρχείο 1.txt", " x", " x 1.txt"),
    ], [true, false])
    func deletingAWordTakesItsSpaceAlong(_ row: (name: String, replacement: String, expected: String), keepExtension: Bool) throws {
        let matcher = try NameMatcher(term: "Αρχείο", caseSensitive: false, useRegex: false)
        let item = FoundItem(url: URL(fileURLWithPath: "/x/" + row.name), isDirectory: false, depth: 2, fileID: nil)
        #expect(matcher.proposedName(for: item, replacement: row.replacement, keepExtension: keepExtension,
                                     transform: .none) == row.expected)
    }

    // A batch builds the name row by row, so the dash left at an end is often
    // there to join what the next row adds: only the doubled one goes.
    @Test(arguments: [("1_Αρχείο.txt", "1_x.txt"), ("Α-Αρχείο-Β.txt", "Α-Βx.txt")])
    func aBatchKeepsTheDashForTheNextRow(name: String, expected: String) {
        let item = FoundItem(url: URL(fileURLWithPath: "/x/" + name), isDirectory: false, depth: 2, fileID: nil)
        let rules = [BatchRule(kind: .currentName), BatchRule(kind: .replace, text: "Αρχείο"), BatchRule(kind: .text, text: "x")]
        #expect(BatchRenamer.name(for: item, rules: rules, position: 0) == expected)
    }
}
