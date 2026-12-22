import Foundation

/// What the Library screen shows: media type, facts, words typed into search, and the order.
public struct LibraryQuery: Sendable, Hashable {
    public enum Media: String, Sendable, CaseIterable, Identifiable {
        case all, photos, videos
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }
    public enum Fact: String, Sendable, CaseIterable, Identifiable {
        case favorites, screenshots, livePhotos, raw, edited, inCloud
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .favorites: return "Favorites"
            case .screenshots: return "Screenshots"
            case .livePhotos: return "Live Photos"
            case .raw: return "RAW"
            case .edited: return "Edited"
            case .inCloud: return "Original in iCloud"
            }
        }
        var sql: String {
            switch self {
            case .favorites: return "a.favorite=1"
            case .screenshots: return "(a.traits & \(AssetTraits.screenshot.rawValue))<>0"
            case .livePhotos: return "(a.traits & \(AssetTraits.livePhoto.rawValue))<>0"
            case .raw: return "(a.traits & \(AssetTraits.raw.rawValue))<>0"
            case .edited: return "(a.traits & \(AssetTraits.edited.rawValue))<>0"
            case .inCloud: return "a.cloud_only=1"
            }
        }
    }
    public enum Order: String, Sendable, CaseIterable, Identifiable {
        case newest, oldest, largest, smallest, type
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .newest: return "Newest first"
            case .oldest: return "Oldest first"
            case .largest: return "Largest first"
            case .smallest: return "Smallest first"
            case .type: return "By type"
            }
        }
        var sql: String {
            switch self {
            case .newest: return "a.created DESC"
            case .oldest: return "a.created ASC"
            case .largest: return "a.size DESC"
            case .smallest: return "a.size ASC"
            // Videos, then screenshots, then RAW, Live Photos and the rest.
            case .type: return "a.kind DESC,(a.traits & 1) DESC,(a.traits & 4) DESC,(a.traits & 2) DESC,a.created DESC"
            }
        }
    }

    public var media = Media.all
    public var facts: Set<Fact> = []
    public var category: PhotoCategory?
    public var search = ""
    public var order = Order.newest
    public init() {}
    public init(category: PhotoCategory) { self.category = category }

    public var isFiltered: Bool { media != .all || !facts.isEmpty || category != nil || !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Words with a meaning, and those without one. There is no text in the index to search, only facts.
    public struct Terms: Sendable, Equatable {
        public var conditions: [String] = []
        public var values: [String] = []
        public var unknown: [String] = []
    }

    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    public static func parse(_ text: String) -> Terms {
        var t = Terms()
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) {
            if let year = Int(word), (1900...2100).contains(year) {
                t.conditions.append("strftime('%Y',a.created,'unixepoch','localtime')=?"); t.values.append(word)
            } else if word.count >= 3, let m = months.firstIndex(where: { $0.hasPrefix(word) }) {
                t.conditions.append("strftime('%m',a.created,'unixepoch','localtime')=?"); t.values.append(m < 9 ? "0\(m + 1)" : "\(m + 1)")
            } else if ["video", "videos"].contains(word) { t.conditions.append("a.kind=2")
            } else if ["photo", "photos"].contains(word) { t.conditions.append("a.kind=1")
            } else if ["favorite", "favorites", "favourite", "favourites"].contains(word) { t.conditions.append(Fact.favorites.sql)
            } else if ["screenshot", "screenshots"].contains(word) { t.conditions.append(Fact.screenshots.sql)
            } else if ["live"].contains(word) { t.conditions.append(Fact.livePhotos.sql)
            } else if word == "raw" { t.conditions.append(Fact.raw.sql)
            } else if ["edited"].contains(word) { t.conditions.append(Fact.edited.sql)
            } else if ["icloud", "cloud"].contains(word) { t.conditions.append(Fact.inCloud.sql)
            } else if ["blurry", "blurred"].contains(word) { t.conditions.append("n.blurry=1")
            } else if word.count >= 3, let c = PhotoCategory.allCases.first(where: { $0.title.lowercased().hasPrefix(word) || $0.rawValue.hasPrefix(word) }) {
                t.conditions.append("COALESCE(c.category,n.category)=?"); t.values.append(c.rawValue)
            } else { t.unknown.append(word) }
        }
        return t
    }

    var sql: (sql: String, values: [SQLValue], order: String) {
        var parts = facts.sorted { $0.rawValue < $1.rawValue }.map(\.sql), values: [SQLValue] = []
        switch media {
        case .all: break
        case .photos: parts.append("a.kind=1")
        case .videos: parts.append("a.kind=2")
        }
        if let category { parts.append("COALESCE(c.category,n.category)=?"); values.append(.text(category.rawValue)) }
        let t = Self.parse(search)
        parts += t.conditions
        values += t.values.map { .text($0) }
        // Nothing can match a word the index does not know, and showing everything instead would mislead.
        if !t.unknown.isEmpty { parts.append("0") }
        return (parts.isEmpty ? "1" : parts.joined(separator: " AND "), values, order.sql)
    }
}
