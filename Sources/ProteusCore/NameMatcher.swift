import Foundation

/// Decides whether a file name matches the search term and computes the new name.
///
/// Names are read as Finder shows them: a slash in a name is a colon on disk.
public struct NameMatcher: Sendable {
    public let term: String
    public let caseSensitive: Bool
    public let useRegex: Bool
    /// Whether "αρχειο" finds "Αρχείο", and a plain space finds the
    /// no-break and narrow spaces that look just like it. Never with a regex.
    public let ignoresVariants: Bool
    private let regex: NSRegularExpression?
    private let needle: String

    public init(term: String, caseSensitive: Bool, useRegex: Bool, ignoresVariants: Bool = false) throws {
        self.term = term
        self.caseSensitive = caseSensitive
        self.useRegex = useRegex
        self.ignoresVariants = ignoresVariants && !useRegex
        // The regex engine refuses an empty pattern; here it lists everything.
        if useRegex, !term.isEmpty {
            let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
            regex = try NSRegularExpression(pattern: term.precomposedStringWithCanonicalMapping, options: options)
            needle = ""
        } else {
            regex = nil
            let shown = Self.finderForm(term)
            needle = self.ignoresVariants
                ? Self.folded(shown.precomposedStringWithCanonicalMapping, caseSensitive: caseSensitive) : shown
        }
    }

    private init() {
        (term, needle, caseSensitive, useRegex, ignoresVariants, regex) = ("", "", false, false, false, nil)
    }

    /// Lists every name and changes none.
    public static let everything = NameMatcher()

    /// An empty term lists everything, so a transform or a batch rename can
    /// work on a whole folder.
    public var matchesEverything: Bool { term.isEmpty }

    public func matches(_ name: String) -> Bool {
        matchesEverything || !ranges(inShown: displayed(name)).isEmpty
    }

    /// Returns the name with every occurrence of the term replaced. With an
    /// empty replacement, no doubled space, dash or underscore is left there.
    /// In regex mode the replacement may use $1, $2… for captured groups.
    /// Zero-length regex matches (`x*`, `^`, `\b`) are ignored, so a pattern
    /// can never select or rewrite a name it does not visibly contain.
    public func replacing(in name: String, with replacement: String) -> String {
        if matchesEverything { return name }
        let source = displayed(name)
        let edits = edits(in: source, replacement: replacement)
        guard !edits.isEmpty else { return name }
        let result = NSMutableString(string: source)
        // From the end, so earlier ranges stay valid.
        for edit in edits.reversed() {
            let range = replacement.isEmpty ? Self.withDoubledSeparator(edit.range, in: result) : edit.range
            result.replaceCharacters(in: range, with: edit.text)
        }
        return Self.diskForm(result as String)
    }

    /// A word deleted from between two separators takes the one after it along,
    /// so the words around it stay one space, dash or underscore apart.
    private static func withDoubledSeparator(_ range: NSRange, in text: NSString) -> NSRange {
        let before = Array(text.substring(to: range.location).unicodeScalars.reversed().prefix(while: isSeparator).map(plain).reversed())
        let after = Array(text.substring(from: NSMaxRange(range)).unicodeScalars.prefix(while: isSeparator).map(plain))
        guard let last = before.last, last == after.first else { return range }
        // " - " on both sides goes whole; otherwise only what repeats `last`.
        let extra = before == after ? after.count : after.prefix { $0 == last }.count
        // Every separator is one UTF-16 unit.
        return NSRange(location: range.location, length: range.length + extra)
    }

    private static func isSeparator(_ scalar: UnicodeScalar) -> Bool {
        plain(scalar) == " " || ["-", "_", "–", "—"].contains(scalar)
    }

    /// Every kind of space as a plain one.
    private static func plain(_ scalar: UnicodeScalar) -> UnicodeScalar {
        CharacterSet.whitespaces.contains(scalar) ? " " : scalar
    }

    /// The form of `name` the table shows, and that `ranges` refers to.
    public func displayed(_ name: String) -> String {
        let shown = Self.finderForm(name)
        return useRegex || ignoresVariants ? shown.precomposedStringWithCanonicalMapping : shown
    }

    /// Where the term occurs in a name already in its `displayed` form.
    public func ranges(in shown: String) -> [Range<String.Index>] {
        if matchesEverything { return [] }
        return ranges(inShown: shown).compactMap { Range($0, in: shown) }
    }

    private func edits(in shown: String, replacement: String) -> [(range: NSRange, text: String)] {
        guard let regex else { return literalRanges(in: shown).map { ($0, replacement) } }
        return matches(of: regex, in: shown).map {
            ($0.range, regex.replacementString(for: $0, in: shown, offset: 0, template: replacement))
        }
    }

    private func ranges(inShown shown: String) -> [NSRange] {
        regex.map { matches(of: $0, in: shown).map(\.range) } ?? literalRanges(in: shown)
    }

    private func matches(of regex: NSRegularExpression, in shown: String) -> [NSTextCheckingResult] {
        regex.matches(in: shown, range: NSRange(shown.startIndex..., in: shown)).filter { $0.range.length > 0 }
    }

    private func literalRanges(in shown: String) -> [NSRange] {
        let text = (ignoresVariants ? Self.folded(shown, caseSensitive: caseSensitive) : shown) as NSString
        var options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        if ignoresVariants { options.insert(.diacriticInsensitive) }
        var found: [NSRange] = []
        var start = 0
        while start < text.length {
            let range = text.range(of: needle, options: options, range: NSRange(location: start, length: text.length - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            if !ignoresVariants || isSameWord(text, range) {
                found.append(range)
                start = NSMaxRange(range)
            } else {
                start = NSMaxRange(text.rangeOfComposedCharacterSequence(at: range.location))
            }
        }
        return found
    }
}

extension NameMatcher {
    /// The system's accent-blind search is too generous for renaming, so each
    /// letter it matched is looked at again. A letter typed plain finds its
    /// accented forms, but one typed with an accent (ü, é) finds only itself.
    /// Greek is loose both ways, since its capitals drop their accents.
    /// Cyrillic is never loose: й and ї are letters, not accented и and і.
    private func isSameWord(_ text: NSString, _ range: NSRange) -> Bool {
        // A match that cuts an emoji or an accented letter in two is no match.
        guard NSEqualRanges(text.rangeOfComposedCharacterSequences(for: range), range) else { return false }
        let found = Array(text.substring(with: range))
        let typed = Array(needle)
        return found.count == typed.count && zip(typed, found).allSatisfy(isSameLetter)
    }

    private func isSameLetter(_ typed: Character, _ found: Character) -> Bool {
        let same = caseSensitive ? typed == found : typed.lowercased() == found.lowercased()
        if same || Self.isIn(0x0370...0x03FF, typed) || Self.isIn(0x1F00...0x1FFF, typed) { return true }
        if Self.isIn(0x0400...0x052F, typed) { return false }
        let plain = String(typed).applyingTransform(.stripDiacritics, reverse: false)
        return plain == String(typed)
    }

    private static func isIn(_ block: ClosedRange<UInt32>, _ letter: Character) -> Bool {
        letter.unicodeScalars.first.map { block.contains($0.value) } ?? false
    }

    /// Finder shows a colon on disk as a slash, and never shows a colon.
    public static func finderForm(_ name: String) -> String { name.replacingOccurrences(of: ":", with: "/") }
    static func diskForm(_ name: String) -> String { name.replacingOccurrences(of: "/", with: ":") }

    /// Every kind of space as a plain one and, unless case matters, a final
    /// sigma as any other. Each swap is one UTF-16 unit for one, so ranges
    /// found here hold in the original.
    static func folded(_ text: String, caseSensitive: Bool) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            if scalar == "\t" || scalar.properties.generalCategory == .spaceSeparator { return " " }
            return scalar == "ς" && !caseSensitive ? "σ" : scalar
        }))
    }
}

extension NameMatcher {
    /// The Find & Replace tab's new name: replace, then transform. With
    /// `keepExtension` a file's extension is left exactly as it is.
    public func proposedName(for item: FoundItem, replacement: String, keepExtension: Bool,
                             transform: NameTransform) -> String {
        let parts = NameParts(item.name, isDirectory: item.isDirectory)
        // Only a deletion: spaces typed as part of a replacement are meant.
        let tidy = { replacement.isEmpty ? Self.withoutNewOuterSeparators($0, comparedTo: parts.stem) : $0 }
        guard keepExtension else {
            let new = NameParts(replacing(in: item.name, with: replacement), isDirectory: item.isDirectory)
            return transform.apply(toName: NameParts.join(tidy(new.stem), new.ext), isDirectory: item.isDirectory)
        }
        let stem = transform.apply(to: tidy(replacing(in: parts.stem, with: replacement)))
        return NameParts.join(stem, parts.ext)
    }

    /// Drops the spaces, dashes and underscores a deleted word leaves at either
    /// end of a name. An end that already had one keeps what it has.
    private static func withoutNewOuterSeparators(_ new: String, comparedTo old: String) -> String {
        var result = Substring(new).unicodeScalars
        if old.unicodeScalars.first.map(isSeparator) != true { result = result.drop(while: isSeparator) }
        if old.unicodeScalars.last.map(isSeparator) != true {
            while result.last.map(isSeparator) == true { result.removeLast() }
        }
        return String(result)
    }

    /// Text every match is sure to contain, for the Spotlight index to narrow
    /// by, or nil when there is none. The index knows nothing of look-alike
    /// spaces, final sigmas or Finder's slashes, so it gets the longest piece
    /// of the term without them.
    public var indexTerm: String? {
        guard !useRegex, !matchesEverything else { return nil }
        let unsure: Set<Character> = ["/", ":", "σ", "ς", "Σ"]
        let pieces = term.split(whereSeparator: { $0.isWhitespace || unsure.contains($0) })
        return pieces.max(by: { $0.count < $1.count }).map(String.init)
    }

    /// What to ask the Spotlight index: names with `indexTerm`, or every item.
    /// Not `LIKE "*"` for the latter: the index answers that with nothing.
    public var indexPredicate: NSPredicate {
        indexTerm.map { NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, $0) }
            ?? NSPredicate(format: "%K != %@", NSMetadataItemFSNameKey, "")
    }

    /// True when the only match is in an extension that is being kept, so the
    /// item was found and yet will not change.
    public func matchesOnlyExtension(of item: FoundItem) -> Bool {
        !matchesEverything && matches(item.name) && !matches(NameParts(item.name, isDirectory: item.isDirectory).stem)
    }
}
