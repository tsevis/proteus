import Foundation

public struct FoundItem: Identifiable, Hashable, Sendable {
    public let url: URL
    public let isDirectory: Bool
    public let depth: Int
    /// The file system's identity for the item at scan time, so an action can
    /// tell when something else has since taken its place.
    public let fileID: FileFingerprint?
    public let created: Date?
    public let modified: Date?
    public let size: Int64?
    public let tags: [String]

    public init(url: URL, isDirectory: Bool, depth: Int, fileID: FileFingerprint?,
                created: Date? = nil, modified: Date? = nil, size: Int64? = nil, tags: [String] = []) {
        self.url = url
        self.isDirectory = isDirectory
        self.depth = depth
        self.fileID = fileID
        self.created = created
        self.modified = modified
        self.size = size
        self.tags = tags
    }

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }
}

public struct ScanOptions: Sendable {
    public let includeFiles: Bool
    public let includeFolders: Bool
    public let includeHidden: Bool
    public let filters: ScanFilters

    public init(includeFiles: Bool, includeFolders: Bool, includeHidden: Bool, filters: ScanFilters = ScanFilters()) {
        self.includeFiles = includeFiles
        self.includeFolders = includeFolders
        self.includeHidden = includeHidden
        self.filters = filters
    }
}

public enum FileScanner {
    /// Folders whose contents belong to a tool, not to the user, even when
    /// hidden files are shown.
    static let protectedFolders: Set<String> = [".git", ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd"]

    static let baseKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .fileIdentifierKey, .creationDateKey,
        .contentModificationDateKey, .fileSizeKey, .isHiddenKey,
    ]

    /// Finder tags live in an extended attribute, which makes the walk several
    /// times slower; they are read only when a tag filter needs them.
    static func keys(for options: ScanOptions) -> [URLResourceKey] {
        options.filters.tag == nil ? baseKeys : baseKeys + [.tagNamesKey]
    }

    /// Walks `root` recursively and returns every item whose name matches.
    public static func scan(root: URL, matcher: NameMatcher, options: ScanOptions) throws -> [FoundItem] {
        try survey(root: root, matcher: matcher, options: options).items
    }

    /// Walks `root` recursively: every item whose name matches, and every
    /// folder that was not looked inside, with the reason.
    /// Packages (apps, Photos and Final Cut libraries…) are listed as single
    /// items; nothing inside them is ever offered for renaming.
    public static func survey(root: URL, matcher: NameMatcher, options: ScanOptions) throws -> ScanResult {
        let root = realFolder(root)
        try refuseIfInsidePackage(root)
        var enumOptions: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHidden { enumOptions.insert(.skipsHiddenFiles) }

        var skipped: [SkippedPlace] = []
        let keys = keys(for: options)
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: enumOptions,
            errorHandler: { url, error in
                skipped.append(SkippedPlace(url: url, reason: isTooDeep(url, error) ? .tooDeep : .unreadable))
                return true
            }
        ) else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: root.path])
        }

        var results: [FoundItem] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            if protectedFolders.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            if let place = closedPlace(url) { skipped.append(place) }
            if let item = inspect(url, matcher: matcher, options: options) { results.append(item) }
        }
        return ScanResult(items: sorted(results), skipped: skipped)
    }

    /// The enumerator lists nothing for a root that is itself a link, so the
    /// link is followed first.
    public static func realFolder(_ url: URL) -> URL {
        let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        return isLink ? url.resolvingSymlinksInPath() : url
    }

    /// A folder the walk lists but does not enter: a package, a link to a
    /// folder, or one whose contents have paths the system cannot open.
    private static func closedPlace(_ url: URL) -> SkippedPlace? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]) else {
            return isTooLong(url) ? SkippedPlace(url: url, reason: .tooDeep) : nil
        }
        if values.isSymbolicLink == true {
            // Asked afresh: this URL's own values describe the link.
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            return exists && isDirectory.boolValue ? SkippedPlace(url: url, reason: .link) : nil
        }
        guard values.isDirectory == true else { return nil }
        if values.isPackage == true { return SkippedPlace(url: url, reason: .package) }
        return isTooLong(url) ? SkippedPlace(url: url, reason: .tooDeep) : nil
    }

    private static func isTooDeep(_ url: URL, _ error: Error) -> Bool {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return underlying?.code == Int(ENAMETOOLONG) || isTooLong(url)
    }

    /// Measured as the system does: with accents apart from their letters.
    static func isTooLong(_ url: URL) -> Bool {
        url.path.decomposedStringWithCanonicalMapping.utf8.count >= Int(PATH_MAX)
    }

    /// Turns paths Spotlight reported into items, applying every rule the
    /// folder walk applies: inside `root`, not inside a package or a protected
    /// folder, hidden only when asked, and a real match.
    public static func filterIndexHits(_ paths: [String], root: URL, matcher: NameMatcher,
                                       options: ScanOptions) -> [FoundItem] {
        let realRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = realRoot.path
        let rootDepth = realRoot.pathComponents.count
        var packageCache: [String: Bool] = [:]
        let items = paths.compactMap { path -> FoundItem? in
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            guard url.path.hasPrefix(rootPath + "/") else { return nil }
            let inside = url.pathComponents.dropFirst(rootDepth)
            if inside.contains(where: protectedFolders.contains) { return nil }
            if !options.includeHidden, inside.contains(where: { $0.hasPrefix(".") }) { return nil }
            if hasPackageAncestor(url, rootDepth: rootDepth, cache: &packageCache) { return nil }
            return inspect(url, matcher: matcher, options: options)
        }
        return sorted(items)
    }

    /// Items picked one by one (dropped or chosen), not found by a search.
    /// Each is listed itself, never its contents. Anything inside a package
    /// or a protected folder is refused, as the folder walk would.
    public static func items(for urls: [URL]) -> (items: [FoundItem], refused: [String]) {
        let options = ScanOptions(includeFiles: true, includeFolders: true, includeHidden: true)
        var packageCache: [String: Bool] = [:]
        var items: [FoundItem] = []
        var refused: [String] = []
        for url in urls.map(\.standardizedFileURL) {
            guard !url.pathComponents.contains(where: protectedFolders.contains),
                  !hasPackageAncestor(url, rootDepth: 1, cache: &packageCache),
                  let item = inspect(url, matcher: .everything, options: options) else {
                refused.append(url.lastPathComponent)
                continue
            }
            items.append(item)
        }
        return (sorted(items), refused)
    }

    /// Items added by hand and, with `withContents`, everything inside the
    /// folders among them that `options` allow. The picked items themselves
    /// are always listed.
    public static func added(_ urls: [URL], withContents: Bool, options: ScanOptions) throws -> AddedItems {
        let picked = items(for: urls)
        guard withContents else { return AddedItems(items: picked.items, refused: picked.refused, skipped: []) }
        let inside = try picked.items.filter(\.isDirectory).map {
            try survey(root: $0.url, matcher: .everything, options: options)
        }
        // A folder dropped together with one inside it is walked twice.
        let all = Dictionary((picked.items + inside.flatMap(\.items)).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<SkippedPlace>()
        return AddedItems(items: sorted(Array(all.values)), refused: picked.refused,
                          skipped: (picked.items.compactMap { closedPlace($0.url) } + inside.flatMap(\.skipped)).filter { seen.insert($0).inserted })
    }

    /// The enumerator skips packages below the root, never the root itself:
    /// a Photos library opened as the folder would be walked like any other.
    public static func refuseIfInsidePackage(_ root: URL) throws {
        var url = root.standardizedFileURL
        while url.pathComponents.count > 1 {
            if (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                throw CocoaError(.fileReadNoPermission, userInfo: [
                    NSLocalizedDescriptionKey: String(localized: "“\(url.lastPathComponent)” is a package (an app or a library). Proteus does not work inside packages."),
                ])
            }
            url = url.deletingLastPathComponent()
        }
    }

    static func hasPackageAncestor(_ url: URL, rootDepth: Int, cache: inout [String: Bool]) -> Bool {
        var parent = url.deletingLastPathComponent()
        while parent.pathComponents.count > rootDepth {
            let path = parent.path
            let isPackage = cache[path] ?? ((try? parent.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false)
            cache[path] = isPackage
            if isPackage { return true }
            parent = parent.deletingLastPathComponent()
        }
        return false
    }

    static func inspect(_ url: URL, matcher: NameMatcher, options: ScanOptions) -> FoundItem? {
        // One spelling for `/tmp` and `/private/tmp`, or a file found by a
        // search and added by hand would be listed twice.
        let url = url.path.hasPrefix("/private/") ? url.standardizedFileURL : url
        let values = try? url.resourceValues(forKeys: Set(keys(for: options)))
        let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
        if !options.includeHidden, values?.isHidden == true { return nil }
        guard isDir ? options.includeFolders : options.includeFiles else { return nil }
        guard matcher.matches(url.lastPathComponent) else { return nil }
        let item = FoundItem(
            url: url, isDirectory: isDir,
            // Counted from the volume's root, so items from different searches
            // and from the hand-picked list order correctly against each other.
            depth: url.standardizedFileURL.pathComponents.count,
            fileID: values.map(FileFingerprint.init),
            created: values?.creationDate, modified: values?.contentModificationDate,
            size: values?.fileSize.map(Int64.init), tags: values?.tagNames ?? []
        )
        return options.filters.accepts(item) ? item : nil
    }

    /// In Finder's order. Each path is built once, not at every comparison.
    static func sorted(_ items: [FoundItem]) -> [FoundItem] {
        items.map { (path: $0.url.path, item: $0) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            .map(\.item)
    }

    /// The current identity of whatever is at `url`, or nil if nothing is.
    /// Reads from disk: URLs from the scan cache their resource values.
    public static func fileID(at url: URL) -> FileFingerprint? {
        let fresh = URL(fileURLWithPath: url.path)
        return (try? fresh.resourceValues(forKeys: [.fileIdentifierKey, .creationDateKey])).map(FileFingerprint.init)
    }
}
