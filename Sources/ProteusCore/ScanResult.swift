import Foundation

/// A folder the search listed or met, but did not look inside.
public struct SkippedPlace: Sendable, Hashable {
    public enum Reason: Sendable, CaseIterable {
        case unreadable, tooDeep, link, package

        /// "Not searched inside, no permission: Private, Old (+3)"
        public func summary(_ names: String) -> String {
            switch self {
            case .unreadable: String(localized: "Not searched, could not be read (check permissions): \(names)")
            case .tooDeep: String(localized: "Not searched, the path is too long for macOS: \(names)")
            case .link: String(localized: "Not searched inside, links to other folders: \(names)")
            case .package: String(localized: "Not searched inside, packages: \(names)")
            }
        }
    }

    public let path: String
    public let reason: Reason

    init(url: URL, reason: Reason) {
        path = url.path
        self.reason = reason
    }

    public var name: String { (path as NSString).lastPathComponent }

    static let namesShown = 5

    /// One line per reason, naming the first few places and counting the rest.
    public static func notes(_ places: [SkippedPlace]) -> [String] {
        Reason.allCases.compactMap { reason in
            let names = places.filter { $0.reason == reason }.map { NameMatcher.finderForm($0.name) }
            guard !names.isEmpty else { return nil }
            let rest = names.count - namesShown
            return reason.summary(names.prefix(namesShown).joined(separator: ", ") + (rest > 0 ? " (+\(rest))" : ""))
        }
    }
}

public struct ScanResult: Sendable {
    public let items: [FoundItem]
    public let skipped: [SkippedPlace]

    public init(items: [FoundItem], skipped: [SkippedPlace]) {
        self.items = items
        self.skipped = skipped
    }
}

/// What adding files and folders by hand brought into the list.
public struct AddedItems: Sendable {
    public let items: [FoundItem]
    /// Names of items inside a package or a protected folder.
    public let refused: [String]
    public let skipped: [SkippedPlace]
}
