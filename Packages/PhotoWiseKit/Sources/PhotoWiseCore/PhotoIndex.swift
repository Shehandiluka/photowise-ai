import Foundation

public struct LibraryStats: Sendable, Equatable {
    public var totalAssets = 0
    public var images = 0
    public var videos = 0
    public var imageBytes: Int64 = 0
    public var videoBytes: Int64 = 0
    /// Assets whose size the library reported. The rest are estimates.
    public var exactSizeCount = 0
    public var analyzed = 0
    public var skipped = 0
    public var pending = 0
    public var screenshots = 0
    public var screenshotBytes: Int64 = 0
    public var blurry = 0
    public var groupCounts: [GroupType: Int] = [:]
    public var extraCopies = 0
    /// Bytes in unprotected extra copies from exact and near groups only, counting each asset once.
    public var potentialSavings: Int64 = 0
    public var deletedCount = 0
    public var deletedBytes: Int64 = 0
    public var skipReasons: [SkipReason: Int] = [:]

    public init() {}
    public var totalBytes: Int64 { imageBytes + videoBytes }
    /// Screenshots are photos too. This is the part to show next to them, so that the slices add up to the total.
    public var otherPhotos: Int { images - screenshots }
    public var otherPhotoBytes: Int64 { imageBytes - screenshotBytes }

    /// Originals found on this iPhone, in iCloud only, and not checked, as of each item's last check.
    public var localOriginals = 0
    public var localBytes: Int64 = 0
    public var cloudOriginals = 0
    public var cloudBytes: Int64 = 0
    public var unknownLocation: Int { totalAssets - localOriginals - cloudOriginals }
}

public struct DeletionLogEntry: Sendable, Hashable, Identifiable {
    public var id: Int
    public var date: Date
    public var deletedCount: Int
    public var failedCount: Int
    public var bytes: Int64
}

public struct YearTotal: Sendable, Hashable, Identifiable {
    public var year: Int
    public var count: Int
    public var bytes: Int64
    public var videoBytes: Int64
    public var id: Int { year }
    public var photoBytes: Int64 { bytes - videoBytes }
    public init(year: Int, count: Int, bytes: Int64, videoBytes: Int64) {
        self.year = year; self.count = count; self.bytes = bytes; self.videoBytes = videoBytes
    }
}

public struct GroupTotal: Sendable, Hashable {
    public var type: GroupType
    public var kind: MediaKind
    public var groups: Int
    /// Distinct assets.
    public var items: Int
    public var extraBytes: Int64
}

public enum GroupOrder: String, Sendable, CaseIterable, Identifiable {
    case savings, newest, oldest, confidence
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .savings: return "Largest first"
        case .newest: return "Newest first"
        case .oldest: return "Oldest first"
        case .confidence: return "Most certain first"
        }
    }
    private static let date = "(SELECT MIN(a.created) FROM group_members m JOIN assets a ON a.id=m.asset_id WHERE m.group_id=g.id)"
    var sql: String {
        switch self {
        case .savings: return "g.savings DESC"
        case .newest: return "\(Self.date) DESC"
        case .oldest: return "\(Self.date) ASC"
        case .confidence: return "g.level DESC,g.savings DESC"
        }
    }
}

public enum AssetFilter: Sendable, Hashable {
    case all, screenshots, blurry, videosBySize, screenRecordings, category(PhotoCategory), skipped, favorites, library(LibraryQuery)
}

public struct IndexedPhoto: Sendable, Identifiable, Hashable {
    public var asset: PhotoAssetRecord
    public var quality: QualityReport?
    public var category: PhotoCategory?
    public var id: String { asset.id }
}

/// The persistent index. Everything the app knows about the library lives here; photos themselves never do.
public actor PhotoIndex {
    private let db: SQLiteConnection
    static let schemaVersion = 3

    public init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try Self.migrate(db)
    }

    public static func inMemory() throws -> PhotoIndex { try PhotoIndex(path: ":memory:") }

    private static func migrate(_ db: SQLiteConnection) throws {
        try db.query("PRAGMA journal_mode=WAL") { _ in }
        try db.execute("PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;")
        let version = try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0
        if version < 1 { try createV1(db) }
        if version < 2 { try upgradeToV2(db) }
        if version < 3 { try upgradeToV3(db) }
    }

    /// Two more tables: small grey copies for telling copies from other shots, and what was sent to a computer.
    private static func upgradeToV3(_ db: SQLiteConnection) throws {
        try db.transaction {
            try db.execute("""
            CREATE TABLE thumbprints(asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE, pixels BLOB NOT NULL) WITHOUT ROWID;
            CREATE TABLE backups(asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE, modified REAL, sent_at REAL NOT NULL) WITHOUT ROWID;
            PRAGMA user_version=3;
            """)
        }
    }

    /// Adds columns and one table. Nothing that exists is changed or removed.
    private static func upgradeToV2(_ db: SQLiteConnection) throws {
        try db.transaction {
            try db.execute("""
            ALTER TABLE analysis ADD COLUMN preview_edge INTEGER;
            ALTER TABLE groups ADD COLUMN level INTEGER NOT NULL DEFAULT 2;
            ALTER TABLE groups ADD COLUMN kind INTEGER NOT NULL DEFAULT 1;
            CREATE TABLE video_signatures(asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE, frames BLOB NOT NULL) WITHOUT ROWID;
            PRAGMA user_version=2;
            """)
        }
    }

    static func createV1(_ db: SQLiteConnection) throws {
        try db.transaction {
            try db.execute("""
            CREATE TABLE assets(
              id TEXT PRIMARY KEY, kind INTEGER NOT NULL, created REAL, modified REAL,
              width INTEGER NOT NULL, height INTEGER NOT NULL, duration REAL NOT NULL,
              size INTEGER NOT NULL, size_exact INTEGER NOT NULL,
              favorite INTEGER NOT NULL, hidden INTEGER NOT NULL, traits INTEGER NOT NULL, burst TEXT,
              cloud_only INTEGER, status INTEGER NOT NULL, skip_reason TEXT, analyzed_at REAL,
              seen INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
            CREATE INDEX assets_status ON assets(status, created);
            CREATE INDEX assets_created ON assets(created);
            CREATE INDEX assets_kind_size ON assets(kind, size);
            CREATE TABLE analysis(
              asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE,
              phash INTEGER, dhash INTEGER, reliable INTEGER NOT NULL, feature BLOB, quality TEXT, overall INTEGER,
              blurry INTEGER NOT NULL DEFAULT 0, face_quality REAL, category TEXT, content_hash TEXT, version INTEGER NOT NULL) WITHOUT ROWID;
            CREATE INDEX analysis_blurry ON analysis(blurry) WHERE blurry=1;
            CREATE INDEX analysis_category ON analysis(category);
            CREATE TABLE corrections(asset_id TEXT PRIMARY KEY, category TEXT NOT NULL) WITHOUT ROWID;
            CREATE TABLE groups(id TEXT PRIMARY KEY, type TEXT NOT NULL, confidence REAL NOT NULL, keep_id TEXT, reasons TEXT NOT NULL, savings INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
            CREATE INDEX groups_type ON groups(type, savings);
            CREATE TABLE group_members(
              group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
              asset_id TEXT NOT NULL, position INTEGER NOT NULL, similarity REAL NOT NULL,
              PRIMARY KEY(group_id, asset_id)) WITHOUT ROWID;
            CREATE INDEX group_members_asset ON group_members(asset_id);
            CREATE TABLE reviewed_groups(group_id TEXT PRIMARY KEY, reviewed_at REAL NOT NULL) WITHOUT ROWID;
            CREATE TABLE decisions(asset_id TEXT PRIMARY KEY, decision TEXT NOT NULL, decided_at REAL NOT NULL) WITHOUT ROWID;
            CREATE TABLE sessions(id TEXT PRIMARY KEY, started REAL NOT NULL, completed REAL, scanned INTEGER NOT NULL, skipped INTEGER NOT NULL, errors INTEGER NOT NULL, status TEXT NOT NULL) WITHOUT ROWID;
            CREATE INDEX sessions_started ON sessions(started);
            CREATE TABLE deletions(id INTEGER PRIMARY KEY AUTOINCREMENT, date REAL NOT NULL, deleted INTEGER NOT NULL, failed INTEGER NOT NULL, bytes INTEGER NOT NULL);
            PRAGMA user_version=1;
            """)
        }
    }

    // MARK: Asset rows

    private static let assetColumns = "a.id,a.kind,a.created,a.modified,a.width,a.height,a.duration,a.size,a.size_exact,a.favorite,a.hidden,a.traits,a.burst,a.cloud_only,a.status,a.skip_reason,a.analyzed_at"
    private static let assetColumnCount = 17

    private static func asset(_ r: SQLiteConnection.Row) -> PhotoAssetRecord {
        PhotoAssetRecord(
            id: r.string(0) ?? "", kind: MediaKind(rawValue: r.int(1)) ?? .image, creationDate: r.date(2), modificationDate: r.date(3),
            pixelWidth: r.int(4), pixelHeight: r.int(5), duration: r.double(6), fileSize: Int64(r.int(7)), isFileSizeExact: r.bool(8),
            isFavorite: r.bool(9), isHidden: r.bool(10), traits: AssetTraits(rawValue: r.int(11)), burstIdentifier: r.string(12),
            isCloudOnly: r.optionalInt(13).map { $0 != 0 }, scanStatus: ScanStatus(rawValue: r.int(14)) ?? .pending,
            skipReason: r.string(15).flatMap(SkipReason.init(rawValue:)), lastAnalyzedAt: r.date(16)
        )
    }

    private static func quality(_ json: String?) -> QualityReport? {
        json.flatMap { try? JSONDecoder().decode(QualityReport.self, from: Data($0.utf8)) }
    }

    /// Records a batch from the library and returns the assets that are new or have changed since last time.
    public func sync(_ batch: [PhotoAssetRecord], pass: Int) throws -> [PhotoAssetRecord] {
        try db.transaction {
            var changed: [PhotoAssetRecord] = []
            for a in batch {
                let known = try db.query("SELECT modified,width,height FROM assets WHERE id=?", [.text(a.id)]) {
                    ($0.date(0), $0.int(1), $0.int(2))
                }.first
                if let known, known.1 == a.pixelWidth, known.2 == a.pixelHeight, Self.sameInstant(known.0, a.modificationDate) {
                    try db.run("UPDATE assets SET seen=?,favorite=?,hidden=? WHERE id=?", [SQLValue(pass), SQLValue(a.isFavorite), SQLValue(a.isHidden), .text(a.id)])
                } else {
                    changed.append(a)
                }
            }
            return changed
        }
    }

    static func sameInstant(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a.timeIntervalSince(b)) < 0.001
        default: return false
        }
    }

    /// Stores new or changed assets as pending and discards any analysis of the old version.
    public func storePending(_ assets: [PhotoAssetRecord], pass: Int) throws {
        try db.transaction {
            for a in assets {
                try db.run("DELETE FROM analysis WHERE asset_id=?", [.text(a.id)])
                try db.run("DELETE FROM video_signatures WHERE asset_id=?", [.text(a.id)])
                try db.run("DELETE FROM thumbprints WHERE asset_id=?", [.text(a.id)])
                // A mark was made on the old picture, so it does not carry over to the new one.
                try db.run("DELETE FROM decisions WHERE asset_id=?", [.text(a.id)])
                try db.run("""
                INSERT INTO assets(id,kind,created,modified,width,height,duration,size,size_exact,favorite,hidden,traits,burst,cloud_only,status,skip_reason,analyzed_at,seen)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,0,NULL,NULL,?)
                ON CONFLICT(id) DO UPDATE SET kind=excluded.kind,created=excluded.created,modified=excluded.modified,width=excluded.width,height=excluded.height,
                  duration=excluded.duration,size=excluded.size,size_exact=excluded.size_exact,favorite=excluded.favorite,hidden=excluded.hidden,
                  traits=excluded.traits,burst=excluded.burst,cloud_only=excluded.cloud_only,status=0,skip_reason=NULL,analyzed_at=NULL,seen=excluded.seen
                """, [
                    .text(a.id), SQLValue(a.kind.rawValue), SQLValue(a.creationDate), SQLValue(a.modificationDate), SQLValue(a.pixelWidth), SQLValue(a.pixelHeight),
                    .real(a.duration), .int(a.fileSize), SQLValue(a.isFileSizeExact), SQLValue(a.isFavorite), SQLValue(a.isHidden),
                    SQLValue(a.traits.rawValue), SQLValue(a.burstIdentifier), SQLValue(a.isCloudOnly), SQLValue(pass),
                ])
            }
        }
    }

    public func nextPass() throws -> Int { (try db.query("SELECT COALESCE(MAX(seen),0) FROM assets") { $0.int(0) }.first ?? 0) + 1 }

    /// Drops assets the library no longer shows us. Call only after a full, successful enumeration.
    @discardableResult
    public func pruneUnseen(pass: Int) throws -> Int {
        let gone = try db.query("SELECT id FROM assets WHERE seen<>?", [SQLValue(pass)]) { $0.string(0) ?? "" }
        try removeAssets(gone)
        return gone.count
    }

    public func removeAssets(_ ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try db.transaction {
            for id in ids {
                try db.run("DELETE FROM group_members WHERE asset_id=?", [.text(id)])
                try db.run("DELETE FROM decisions WHERE asset_id=?", [.text(id)])
                try db.run("DELETE FROM corrections WHERE asset_id=?", [.text(id)])
                try db.run("UPDATE groups SET keep_id=NULL WHERE keep_id=?", [.text(id)])
                try db.run("DELETE FROM assets WHERE id=?", [.text(id)])
            }
            try db.run("DELETE FROM groups WHERE id IN (SELECT g.id FROM groups g LEFT JOIN group_members m ON m.group_id=g.id GROUP BY g.id HAVING COUNT(m.asset_id)<2)")
        }
    }

    public func pending(limit: Int) throws -> [PhotoAssetRecord] {
        try db.query("SELECT \(Self.assetColumns) FROM assets a WHERE status=0 ORDER BY created DESC LIMIT ?", [SQLValue(limit)], Self.asset)
    }

    public func asset(_ id: String) throws -> PhotoAssetRecord? {
        try db.query("SELECT \(Self.assetColumns) FROM assets a WHERE id=?", [.text(id)], Self.asset).first
    }

    public func assets(_ ids: [String]) throws -> [PhotoAssetRecord] { try ids.compactMap { try asset($0) } }

    public func requeueSkipped() throws { try db.run("UPDATE assets SET status=0,skip_reason=NULL WHERE status=2") }

    /// Assets analysed by an older version of the algorithms. Marks, reviews and corrections are kept.
    public func requeueStale() throws {
        try db.run("UPDATE assets SET status=0,skip_reason=NULL WHERE status=1 AND id IN (SELECT asset_id FROM analysis WHERE version<>?)", [SQLValue(ImageAnalysisRecord.currentVersion)])
    }

    /// Items analysed while Vision was unavailable, for example in the background, get another turn.
    public func requeueMissingFeaturePrints() throws {
        try db.run("UPDATE assets SET status=0 WHERE status=1 AND (traits & 1)=0 AND id IN (SELECT asset_id FROM analysis WHERE feature IS NULL)")
    }

    /// Items judged by a tiny copy because the real preview was in iCloud. Worth repeating only when it can be fetched.
    public func requeueSmallPreviews() throws {
        try db.run("UPDATE assets SET status=0 WHERE status=1 AND id IN (SELECT n.asset_id FROM analysis n JOIN assets a ON a.id=n.asset_id WHERE n.preview_edge<240 AND MAX(a.width,a.height)>=480)")
    }

    // MARK: Analysis

    public enum AnalysisOutcome: Sendable {
        case success(ImageAnalysisRecord, isCloudOnly: Bool?)
        case skipped(SkipReason)
    }

    /// One transaction per batch: this is the scan checkpoint.
    public func save(_ outcomes: [(id: String, outcome: AnalysisOutcome)], at date: Date = Date()) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try db.transaction {
            for (id, outcome) in outcomes {
                switch outcome {
                case .skipped(let reason):
                    try db.run("UPDATE assets SET status=2,skip_reason=?,cloud_only=CASE WHEN ?='cloudOnly' THEN 1 ELSE cloud_only END WHERE id=?", [.text(reason.rawValue), .text(reason.rawValue), .text(id)])
                case .success(let r, let cloudOnly):
                    // The row may have been pruned while this asset was being analysed.
                    guard try db.run("UPDATE assets SET status=1,skip_reason=NULL,analyzed_at=?,cloud_only=? WHERE id=?", [SQLValue(date), SQLValue(cloudOnly), .text(id)]) > 0 else { continue }
                    let q = try r.quality.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
                    try db.run("""
                    INSERT OR REPLACE INTO analysis(asset_id,phash,dhash,reliable,feature,quality,overall,blurry,face_quality,category,content_hash,version,preview_edge)
                    VALUES(?,?,?,?,?,?,?,?,?,?,(SELECT content_hash FROM analysis WHERE asset_id=?),?,?)
                    """, [
                        .text(id), SQLValue(r.perceptualHash), SQLValue(r.differenceHash), SQLValue(r.hashIsReliable), SQLValue(r.featurePrint?.data),
                        SQLValue(q), SQLValue(r.quality?.overall), SQLValue(r.quality?.has(.blurry) ?? false), SQLValue(r.faceQuality),
                        SQLValue(r.category?.rawValue), .text(id), SQLValue(r.analysisVersion), SQLValue(r.previewEdge),
                    ])
                    if let t = r.thumbprint { try db.run("INSERT OR REPLACE INTO thumbprints(asset_id,pixels) VALUES(?,?)", [.text(id), SQLValue(t.data)]) }
                }
            }
        }
    }

    /// Assets that could be byte-identical: same type, dimensions and reported size as another, and not hashed yet.
    public func exactCandidates() throws -> [PhotoAssetRecord] {
        try db.query("""
        SELECT \(Self.assetColumns) FROM assets a JOIN analysis n ON n.asset_id=a.id
        JOIN (SELECT kind k,width w,height h,size s FROM assets WHERE size_exact=1 AND size>0 GROUP BY kind,width,height,size HAVING COUNT(*)>1) d
          ON a.kind=d.k AND a.width=d.w AND a.height=d.h AND a.size=d.s
        WHERE a.size_exact=1 AND n.content_hash IS NULL
        """, [], Self.asset)
    }

    public func saveContentHash(_ hash: String, for id: String) throws {
        try db.run("UPDATE analysis SET content_hash=? WHERE asset_id=?", [.text(hash), .text(id)])
    }

    /// Videos without a signature that have another of about the same length and shape. The rest need none.
    public func videoSignatureCandidates() throws -> [PhotoAssetRecord] {
        let videos = try db.query("SELECT \(Self.assetColumns) FROM assets a WHERE kind=2 AND status=1 AND duration>0 ORDER BY duration,id", [], Self.asset)
        let done = Set(try db.query("SELECT asset_id FROM video_signatures") { $0.string(0) ?? "" })
        var wanted = Set<String>()
        for (i, a) in videos.enumerated() {
            for b in videos[(i + 1)...] {
                guard b.duration - a.duration <= GroupingEngine.durationTolerance(a.duration) else { break }
                if a.aspectRatio > 0, b.aspectRatio > 0, max(a.aspectRatio, b.aspectRatio) / min(a.aspectRatio, b.aspectRatio) <= 1.03 { wanted.insert(a.id); wanted.insert(b.id) }
            }
        }
        return videos.filter { wanted.contains($0.id) && !done.contains($0.id) }
    }

    public func saveVideoSignature(_ s: VideoSignature, for id: String) throws {
        // The asset may have been removed while its frames were read.
        try db.run("INSERT OR REPLACE INTO video_signatures(asset_id,frames) SELECT id,? FROM assets WHERE id=?", [SQLValue(s.data), .text(id)])
    }

    // MARK: Groups

    public func groupingRows() throws -> [GroupingRow] {
        let n = Self.assetColumnCount
        return try db.query("SELECT \(Self.assetColumns),n.phash,n.dhash,n.reliable,n.feature,n.quality,n.face_quality,n.content_hash,n.preview_edge,v.frames FROM assets a JOIN analysis n ON n.asset_id=a.id LEFT JOIN video_signatures v ON v.asset_id=a.id WHERE a.status=1") { r in
            let asset = Self.asset(r)
            return GroupingRow(
                asset: asset,
                analysis: ImageAnalysisRecord(
                    assetIdentifier: asset.id, perceptualHash: r.hash(n), differenceHash: r.hash(n + 1), hashIsReliable: r.bool(n + 2),
                    featurePrint: r.data(n + 3).flatMap(FeatureVector.init(data:)), quality: Self.quality(r.string(n + 4)), faceQuality: r.optionalDouble(n + 5), previewEdge: r.optionalInt(n + 7)
                ),
                contentHash: r.string(n + 6), video: r.data(n + 8).flatMap(VideoSignature.init(data:))
            )
        }
    }

    public func replaceGroups(_ groups: [DuplicateGroup], policy: ProtectionPolicy = ProtectionPolicy(), now: Date = Date()) throws {
        try db.transaction {
            try db.run("DELETE FROM group_members")
            try db.run("DELETE FROM groups")
            for g in groups {
                var savings: Int64 = 0
                // Only groups PhotoWise is sure of count towards a promise of space.
                if g.level >= .high { for a in try assets(g.assetIdentifiers) where a.id != g.recommendedKeepIdentifier && policy.protections(for: a, now: now).isEmpty { savings += a.fileSize } }
                try db.run("INSERT INTO groups(id,type,confidence,keep_id,reasons,savings,level,kind) VALUES(?,?,?,?,?,?,?,?)",
                           [.text(g.id), .text(g.type.rawValue), .real(g.confidence), SQLValue(g.recommendedKeepIdentifier), .text(g.reasons.joined(separator: "\n")), .int(savings), SQLValue(g.level.rawValue), SQLValue(g.kind.rawValue)])
                for (i, m) in g.members.enumerated() {
                    try db.run("INSERT INTO group_members(group_id,asset_id,position,similarity) VALUES(?,?,?,?)", [.text(g.id), .text(m.assetIdentifier), SQLValue(i), .real(m.similarity)])
                }
            }
            try db.run("DELETE FROM reviewed_groups WHERE group_id NOT IN (SELECT id FROM groups)")
        }
    }

    /// Groups still waiting for a decision, biggest potential saving first.
    public func reviewGroups(_ type: GroupType, kind: MediaKind? = nil, includeReviewed: Bool = false, order: GroupOrder = .savings, limit: Int = 200, offset: Int = 0) throws -> [ReviewGroup] {
        let rows = try db.query("""
        SELECT g.id,g.confidence,g.keep_id,g.reasons,g.level,g.kind FROM groups g
        WHERE g.type=? AND (? IS NULL OR g.kind=?) AND (? OR g.id NOT IN (SELECT group_id FROM reviewed_groups)) ORDER BY \(order.sql),g.id LIMIT ? OFFSET ?
        """, [.text(type.rawValue), SQLValue(kind?.rawValue), SQLValue(kind?.rawValue), SQLValue(includeReviewed), SQLValue(limit), SQLValue(offset)]) {
            ($0.string(0) ?? "", $0.double(1), $0.string(2), ($0.string(3) ?? "").split(separator: "\n").map(String.init), MatchConfidence(rawValue: $0.int(4)) ?? .possible, MediaKind(rawValue: $0.int(5)) ?? .image)
        }
        let n = Self.assetColumnCount
        return try rows.map { id, confidence, keep, reasons, level, kind in
            let items = try db.query("SELECT \(Self.assetColumns),n.quality,m.similarity FROM group_members m JOIN assets a ON a.id=m.asset_id LEFT JOIN analysis n ON n.asset_id=a.id WHERE m.group_id=? ORDER BY m.position", [.text(id)]) {
                ReviewItem(asset: Self.asset($0), quality: Self.quality($0.string(n)), similarity: $0.double(n + 1))
            }
            var group = DuplicateGroup(type: type, members: items.map { GroupMember(assetIdentifier: $0.id, similarity: $0.similarity) },
                                       confidence: confidence, level: level, kind: kind, recommendedKeepIdentifier: keep, reasons: reasons)
            group.id = id
            return ReviewGroup(group: group, items: items)
        }
    }

    /// How many groups of these types still wait for a decision.
    public func waitingGroupCount(_ types: [GroupType]) throws -> Int {
        try types.reduce(0) { sum, type in
            sum + (try db.query("SELECT COUNT(*) FROM groups WHERE type=? AND id NOT IN (SELECT group_id FROM reviewed_groups)", [.text(type.rawValue)]) { $0.int(0) }.first ?? 0)
        }
    }

    public func markReviewed(_ groupID: String, _ reviewed: Bool = true, at date: Date = Date()) throws {
        if reviewed {
            try db.run("INSERT OR REPLACE INTO reviewed_groups(group_id,reviewed_at) VALUES(?,?)", [.text(groupID), SQLValue(date)])
        } else {
            try db.run("DELETE FROM reviewed_groups WHERE group_id=?", [.text(groupID)])
        }
    }

    public func clearReviewed() throws { try db.run("DELETE FROM reviewed_groups") }

    /// Every exact or near group the given assets belong to, so a deletion plan can tell whether a last copy is at risk.
    public func duplicateGroups(containing ids: Set<String>) throws -> [(ids: [String], keep: String?)] {
        var groupIDs = Set<String>()
        for id in ids {
            try db.query("SELECT m.group_id FROM group_members m JOIN groups g ON g.id=m.group_id WHERE m.asset_id=? AND g.type IN ('exact','near')", [.text(id)]) { groupIDs.insert($0.string(0) ?? "") }
        }
        return try groupIDs.sorted().map { id in
            (try db.query("SELECT asset_id FROM group_members WHERE group_id=? ORDER BY position", [.text(id)]) { $0.string(0) ?? "" },
             try db.query("SELECT keep_id FROM groups WHERE id=?", [.text(id)]) { $0.string(0) }.first ?? nil)
        }
    }

    /// What waits for review, per type and media kind. An asset can be in several groups, so these never add up to a library total.
    public func groupTotals() throws -> [GroupTotal] {
        try db.query("""
        SELECT g.type,g.kind,COUNT(DISTINCT g.id),COUNT(DISTINCT m.asset_id),
          (SELECT COALESCE(SUM(savings),0) FROM groups x WHERE x.type=g.type AND x.kind=g.kind AND x.id NOT IN (SELECT group_id FROM reviewed_groups))
        FROM groups g JOIN group_members m ON m.group_id=g.id WHERE g.id NOT IN (SELECT group_id FROM reviewed_groups) GROUP BY g.type,g.kind
        """) { r in
            r.string(0).flatMap(GroupType.init(rawValue:)).map { GroupTotal(type: $0, kind: MediaKind(rawValue: r.int(1)) ?? .image, groups: r.int(2), items: r.int(3), extraBytes: Int64(r.int(4))) }
        }.compactMap { $0 }
    }

    // MARK: Decisions

    public func thumbprints(_ ids: [String]) throws -> [String: Thumbprint] {
        var out: [String: Thumbprint] = [:]
        for id in ids {
            try db.query("SELECT pixels FROM thumbprints WHERE asset_id=?", [.text(id)]) { out[id] = $0.data(0).flatMap(Thumbprint.init(data:)) }
        }
        return out
    }

    // MARK: Backup to a computer

    public func markSent(_ ids: [String], at date: Date = Date()) throws {
        try db.transaction {
            for id in ids { try db.run("INSERT OR REPLACE INTO backups(asset_id,modified,sent_at) SELECT id,modified,? FROM assets WHERE id=?", [SQLValue(date), .text(id)]) }
        }
    }

    /// Items whose present version was sent. One edited since then counts as not sent.
    public func sentIDs() throws -> Set<String> {
        Set(try db.query("SELECT b.asset_id FROM backups b JOIN assets a ON a.id=b.asset_id WHERE b.modified IS a.modified") { $0.string(0) ?? "" })
    }

    private func backupClause(_ shelf: BackupShelf) -> String {
        switch shelf {
        case .largeVideos: return "a.kind=2 AND a.size>=\(BackupShelf.largeVideoBytes)"
        case .videos: return "a.kind=2"
        case .photos: return "a.kind=1 AND (a.traits & 1)=0"
        case .screenshots: return "a.kind=1 AND (a.traits & 1)<>0"
        case .marked: return "a.id IN (SELECT asset_id FROM decisions WHERE decision='selectedForDeletion')"
        case .everything: return "1"
        }
    }

    /// Hidden items stay out: they were hidden for a reason, and the computer may be someone else's.
    public func backupTotals() throws -> [BackupShelf: (count: Int, bytes: Int64)] {
        var out: [BackupShelf: (count: Int, bytes: Int64)] = [:]
        for s in BackupShelf.allCases {
            out[s] = try db.query("SELECT COUNT(*),COALESCE(SUM(a.size),0) FROM assets a WHERE a.hidden=0 AND \(backupClause(s))") { ($0.int(0), Int64($0.int(1))) }.first
        }
        return out
    }

    private static let backupColumns = "a.id,a.kind,a.created,a.size,a.duration,EXISTS(SELECT 1 FROM backups b WHERE b.asset_id=a.id AND b.modified IS a.modified) FROM assets a WHERE a.hidden=0"
    private static func backupItem(_ r: SQLiteConnection.Row) -> BackupItem {
        BackupItem(id: r.string(0) ?? "", kind: MediaKind(rawValue: r.int(1)) ?? .image, date: r.date(2), bytes: Int64(r.int(3)), duration: r.double(4), wasSent: r.bool(5))
    }

    public func backupItems(_ shelf: BackupShelf) throws -> [BackupItem] {
        try db.query("SELECT \(Self.backupColumns) AND \(backupClause(shelf)) ORDER BY a.size DESC,a.id", [], Self.backupItem)
    }

    public func backupItems(ids: [String]) throws -> [BackupItem] {
        try ids.compactMap { try db.query("SELECT \(Self.backupColumns) AND a.id=?", [.text($0)], Self.backupItem).first }
    }

    public func setDecision(_ decision: Decision?, for ids: [String], at date: Date = Date()) throws {
        try db.transaction {
            for id in ids {
                if let decision {
                    try db.run("INSERT OR REPLACE INTO decisions(asset_id,decision,decided_at) VALUES(?,?,?)", [.text(id), .text(decision.rawValue), SQLValue(date)])
                } else {
                    try db.run("DELETE FROM decisions WHERE asset_id=?", [.text(id)])
                }
            }
        }
    }

    public func decisions(_ decision: Decision) throws -> [UserDecision] {
        try db.query("SELECT asset_id,decided_at FROM decisions WHERE decision=? ORDER BY asset_id", [.text(decision.rawValue)]) {
            UserDecision(assetIdentifier: $0.string(0) ?? "", decision: decision, decisionDate: $0.date(1) ?? .distantPast)
        }
    }

    public func correctCategory(_ category: PhotoCategory, for id: String) throws {
        try db.run("INSERT OR REPLACE INTO corrections(asset_id,category) VALUES(?,?)", [.text(id), .text(category.rawValue)])
    }

    // MARK: Lists

    private func whereClause(_ filter: AssetFilter) -> (sql: String, values: [SQLValue], order: String) {
        switch filter {
        case .all: return ("1", [], "a.created DESC")
        case .screenshots: return ("a.kind=1 AND (a.traits & 1)<>0", [], "a.created DESC")
        case .blurry: return ("n.blurry=1 AND a.kind=1 AND (a.traits & 1)=0", [], "n.overall ASC")
        case .videosBySize: return ("a.kind=2", [], "a.size DESC")
        case .screenRecordings: return ("a.kind=2 AND (a.traits & 8)<>0", [], "a.size DESC")
        case .category(let c): return ("COALESCE(c.category,n.category)=?", [.text(c.rawValue)], "a.created DESC")
        case .skipped: return ("a.status=2", [], "a.created DESC")
        case .library(let q): return q.sql
        case .favorites: return ("a.favorite=1", [], "a.created DESC")
        }
    }

    private static let joined = "FROM assets a LEFT JOIN analysis n ON n.asset_id=a.id LEFT JOIN corrections c ON c.asset_id=a.id"

    public func list(_ filter: AssetFilter, limit: Int = 500, offset: Int = 0) throws -> [IndexedPhoto] {
        let w = whereClause(filter), n = Self.assetColumnCount
        return try db.query("SELECT \(Self.assetColumns),n.quality,COALESCE(c.category,n.category) \(Self.joined) WHERE \(w.sql) ORDER BY \(w.order),a.id LIMIT ? OFFSET ?",
                            w.values + [SQLValue(limit), SQLValue(offset)]) {
            IndexedPhoto(asset: Self.asset($0), quality: Self.quality($0.string(n)), category: $0.string(n + 1).flatMap(PhotoCategory.init(rawValue:)))
        }
    }

    public func totals(_ filter: AssetFilter) throws -> (count: Int, bytes: Int64) {
        let w = whereClause(filter)
        return try db.query("SELECT COUNT(*),COALESCE(SUM(a.size),0) \(Self.joined) WHERE \(w.sql)", w.values) { ($0.int(0), Int64($0.int(1))) }.first ?? (0, 0)
    }

    public func categoryTotals() throws -> [PhotoCategory: (count: Int, bytes: Int64)] {
        var out: [PhotoCategory: (Int, Int64)] = [:]
        try db.query("SELECT COALESCE(c.category,n.category) k,COUNT(*),SUM(a.size) \(Self.joined) WHERE k IS NOT NULL GROUP BY k") {
            if let c = $0.string(0).flatMap(PhotoCategory.init(rawValue:)) { out[c] = ($0.int(1), Int64($0.int(2))) }
        }
        return out
    }

    /// Asset counts by capture year, for the dashboard's contact strip.
    public func countsByYear() throws -> [YearTotal] {
        try db.query("SELECT CAST(strftime('%Y',created,'unixepoch','localtime') AS INTEGER) y,COUNT(*),SUM(size),SUM(CASE WHEN kind=2 THEN size ELSE 0 END) FROM assets WHERE created IS NOT NULL GROUP BY y ORDER BY y") {
            YearTotal(year: $0.int(0), count: $0.int(1), bytes: Int64($0.int(2)), videoBytes: Int64($0.int(3)))
        }
    }

    // MARK: Stats

    public func stats(policy: ProtectionPolicy = ProtectionPolicy(), now: Date = Date()) throws -> LibraryStats {
        var s = LibraryStats()
        try db.query("SELECT kind,COUNT(*),COALESCE(SUM(size),0),SUM(size_exact),SUM(status=1),SUM(status=2),SUM(status=0) FROM assets GROUP BY kind") { r in
            if r.int(0) == MediaKind.image.rawValue { s.images = r.int(1); s.imageBytes = Int64(r.int(2)) } else { s.videos = r.int(1); s.videoBytes = Int64(r.int(2)) }
            s.exactSizeCount += r.int(3)
            s.analyzed += r.int(4)
            s.skipped += r.int(5)
            s.pending += r.int(6)
        }
        s.totalAssets = s.images + s.videos
        try db.query("SELECT cloud_only,COUNT(*),SUM(size) FROM assets WHERE cloud_only IS NOT NULL GROUP BY cloud_only") {
            if $0.bool(0) { s.cloudOriginals = $0.int(1); s.cloudBytes = Int64($0.int(2)) } else { s.localOriginals = $0.int(1); s.localBytes = Int64($0.int(2)) }
        }
        (s.screenshots, s.screenshotBytes) = try totals(.screenshots)
        s.blurry = try totals(.blurry).count
        try db.query("SELECT type,COUNT(*) FROM groups WHERE id NOT IN (SELECT group_id FROM reviewed_groups) GROUP BY type") {
            if let t = $0.string(0).flatMap(GroupType.init(rawValue:)) { s.groupCounts[t] = $0.int(1) }
        }
        let extras = try db.query("""
        SELECT DISTINCT \(Self.assetColumns) FROM group_members m JOIN groups g ON g.id=m.group_id JOIN assets a ON a.id=m.asset_id
        WHERE g.type IN ('exact','near') AND g.level>=3 AND g.keep_id IS NOT NULL AND a.id<>g.keep_id AND g.id NOT IN (SELECT group_id FROM reviewed_groups)
        """, [], Self.asset).filter { policy.protections(for: $0, now: now).isEmpty }
        s.extraCopies = extras.count
        s.potentialSavings = extras.reduce(0) { $0 + $1.fileSize }
        try db.query("SELECT COALESCE(SUM(deleted),0),COALESCE(SUM(bytes),0) FROM deletions") { s.deletedCount = $0.int(0); s.deletedBytes = Int64($0.int(1)) }
        try db.query("SELECT skip_reason,COUNT(*) FROM assets WHERE status=2 GROUP BY skip_reason") {
            if let k = $0.string(0).flatMap(SkipReason.init(rawValue:)) { s.skipReasons[k] = $0.int(1) }
        }
        return s
    }

    // MARK: Sessions & deletion log

    public func save(_ session: ScanSession) throws {
        try db.run("INSERT OR REPLACE INTO sessions(id,started,completed,scanned,skipped,errors,status) VALUES(?,?,?,?,?,?,?)",
                   [.text(session.id), SQLValue(session.startDate), SQLValue(session.completionDate), SQLValue(session.scannedCount), SQLValue(session.skippedCount), SQLValue(session.errorCount), .text(session.status.rawValue)])
    }

    public func latestSession() throws -> ScanSession? {
        try db.query("SELECT id,started,completed,scanned,skipped,errors,status FROM sessions ORDER BY started DESC LIMIT 1") {
            ScanSession(id: $0.string(0) ?? "", startDate: $0.date(1) ?? .distantPast, completionDate: $0.date(2), scannedCount: $0.int(3),
                        skippedCount: $0.int(4), errorCount: $0.int(5), status: ScanSessionStatus(rawValue: $0.string(6) ?? "") ?? .failed)
        }.first
    }

    /// A session still marked running at launch means the app was terminated mid-scan.
    @discardableResult
    public func markInterruptedSessions() throws -> Bool {
        try db.run("UPDATE sessions SET status='interrupted' WHERE status IN ('running','paused')") > 0
    }

    public func logDeletion(deleted: Int, failed: Int, bytes: Int64, at date: Date = Date()) throws {
        try db.run("INSERT INTO deletions(date,deleted,failed,bytes) VALUES(?,?,?,?)", [SQLValue(date), SQLValue(deleted), SQLValue(failed), .int(bytes)])
    }

    public func deletionLog(limit: Int = 50) throws -> [DeletionLogEntry] {
        try db.query("SELECT id,date,deleted,failed,bytes FROM deletions ORDER BY id DESC LIMIT ?", [SQLValue(limit)]) {
            DeletionLogEntry(id: $0.int(0), date: $0.date(1) ?? .distantPast, deletedCount: $0.int(2), failedCount: $0.int(3), bytes: Int64($0.int(4)))
        }
    }

    /// Forgets everything PhotoWise has learned. Photos are not touched.
    public func eraseAll() throws {
        try db.transaction {
            for t in ["group_members", "groups", "reviewed_groups", "decisions", "corrections", "video_signatures", "thumbprints", "backups", "analysis", "assets", "sessions", "deletions"] { try db.run("DELETE FROM \(t)") }
        }
        try db.execute("VACUUM")
    }
}
