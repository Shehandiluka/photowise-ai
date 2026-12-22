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
}

public struct DeletionLogEntry: Sendable, Hashable, Identifiable {
    public var id: Int
    public var date: Date
    public var deletedCount: Int
    public var failedCount: Int
    public var bytes: Int64
}

public enum AssetFilter: Sendable, Hashable {
    case all, screenshots, blurry, videosBySize, screenRecordings, category(PhotoCategory), skipped, favorites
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
    static let schemaVersion = 1

    public init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try Self.migrate(db)
    }

    public static func inMemory() throws -> PhotoIndex { try PhotoIndex(path: ":memory:") }

    private static func migrate(_ db: SQLiteConnection) throws {
        try db.query("PRAGMA journal_mode=WAL") { _ in }
        try db.execute("PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;")
        let version = try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0
        guard version < 1 else { return }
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

    /// Puts skipped assets back in the queue, plus any analysed by an older algorithm version.
    public func requeueSkippedAndStale() throws {
        try db.run("UPDATE assets SET status=0,skip_reason=NULL WHERE status=2 OR id IN (SELECT asset_id FROM analysis WHERE version<>?)", [SQLValue(ImageAnalysisRecord.currentVersion)])
    }

    /// Items analysed while Vision was unavailable, for example in the background, get another turn.
    public func requeueMissingFeaturePrints() throws {
        try db.run("UPDATE assets SET status=0 WHERE status=1 AND (traits & 1)=0 AND id IN (SELECT asset_id FROM analysis WHERE feature IS NULL)")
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
                    INSERT OR REPLACE INTO analysis(asset_id,phash,dhash,reliable,feature,quality,overall,blurry,face_quality,category,content_hash,version)
                    VALUES(?,?,?,?,?,?,?,?,?,?,(SELECT content_hash FROM analysis WHERE asset_id=?),?)
                    """, [
                        .text(id), SQLValue(r.perceptualHash), SQLValue(r.differenceHash), SQLValue(r.hashIsReliable), SQLValue(r.featurePrint?.data),
                        SQLValue(q), SQLValue(r.quality?.overall), SQLValue(r.quality?.has(.blurry) ?? false), SQLValue(r.faceQuality),
                        SQLValue(r.category?.rawValue), .text(id), SQLValue(r.analysisVersion),
                    ])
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

    // MARK: Groups

    public func groupingRows() throws -> [GroupingRow] {
        let n = Self.assetColumnCount
        return try db.query("SELECT \(Self.assetColumns),n.phash,n.dhash,n.reliable,n.feature,n.quality,n.face_quality,n.content_hash FROM assets a JOIN analysis n ON n.asset_id=a.id WHERE a.status=1") { r in
            let asset = Self.asset(r)
            return GroupingRow(
                asset: asset,
                analysis: ImageAnalysisRecord(
                    assetIdentifier: asset.id, perceptualHash: r.hash(n), differenceHash: r.hash(n + 1), hashIsReliable: r.bool(n + 2),
                    featurePrint: r.data(n + 3).flatMap(FeatureVector.init(data:)), quality: Self.quality(r.string(n + 4)), faceQuality: r.optionalDouble(n + 5)
                ),
                contentHash: r.string(n + 6)
            )
        }
    }

    public func replaceGroups(_ groups: [DuplicateGroup], policy: ProtectionPolicy = ProtectionPolicy(), now: Date = Date()) throws {
        try db.transaction {
            try db.run("DELETE FROM group_members")
            try db.run("DELETE FROM groups")
            for g in groups {
                var savings: Int64 = 0
                for a in try assets(g.assetIdentifiers) where a.id != g.recommendedKeepIdentifier && policy.protections(for: a, now: now).isEmpty { savings += a.fileSize }
                try db.run("INSERT INTO groups(id,type,confidence,keep_id,reasons,savings) VALUES(?,?,?,?,?,?)",
                           [.text(g.id), .text(g.type.rawValue), .real(g.confidence), SQLValue(g.recommendedKeepIdentifier), .text(g.reasons.joined(separator: "\n")), .int(savings)])
                for (i, m) in g.members.enumerated() {
                    try db.run("INSERT INTO group_members(group_id,asset_id,position,similarity) VALUES(?,?,?,?)", [.text(g.id), .text(m.assetIdentifier), SQLValue(i), .real(m.similarity)])
                }
            }
            try db.run("DELETE FROM reviewed_groups WHERE group_id NOT IN (SELECT id FROM groups)")
        }
    }

    /// Groups still waiting for a decision, biggest potential saving first.
    public func reviewGroups(_ type: GroupType, includeReviewed: Bool = false, limit: Int = 200, offset: Int = 0) throws -> [ReviewGroup] {
        let rows = try db.query("""
        SELECT id,confidence,keep_id,reasons FROM groups WHERE type=? AND (? OR id NOT IN (SELECT group_id FROM reviewed_groups)) ORDER BY savings DESC,id LIMIT ? OFFSET ?
        """, [.text(type.rawValue), SQLValue(includeReviewed), SQLValue(limit), SQLValue(offset)]) {
            ($0.string(0) ?? "", $0.double(1), $0.string(2), ($0.string(3) ?? "").split(separator: "\n").map(String.init))
        }
        let n = Self.assetColumnCount
        return try rows.map { id, confidence, keep, reasons in
            let items = try db.query("SELECT \(Self.assetColumns),n.quality,m.similarity FROM group_members m JOIN assets a ON a.id=m.asset_id LEFT JOIN analysis n ON n.asset_id=a.id WHERE m.group_id=? ORDER BY m.position", [.text(id)]) {
                ReviewItem(asset: Self.asset($0), quality: Self.quality($0.string(n)), similarity: $0.double(n + 1))
            }
            var group = DuplicateGroup(type: type, members: items.map { GroupMember(assetIdentifier: $0.id, similarity: $0.similarity) },
                                       confidence: confidence, recommendedKeepIdentifier: keep, reasons: reasons)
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
    public func duplicateGroups(containing ids: Set<String>) throws -> [[String]] {
        var groupIDs = Set<String>()
        for id in ids {
            try db.query("SELECT m.group_id FROM group_members m JOIN groups g ON g.id=m.group_id WHERE m.asset_id=? AND g.type IN ('exact','near')", [.text(id)]) { groupIDs.insert($0.string(0) ?? "") }
        }
        return try groupIDs.sorted().map { try db.query("SELECT asset_id FROM group_members WHERE group_id=?", [.text($0)]) { $0.string(0) ?? "" } }
    }

    // MARK: Decisions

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
    public func countsByYear() throws -> [(year: Int, count: Int, bytes: Int64)] {
        try db.query("SELECT CAST(strftime('%Y',created,'unixepoch','localtime') AS INTEGER) y,COUNT(*),SUM(size) FROM assets WHERE created IS NOT NULL GROUP BY y ORDER BY y") {
            ($0.int(0), $0.int(1), Int64($0.int(2)))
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
        (s.screenshots, s.screenshotBytes) = try totals(.screenshots)
        s.blurry = try totals(.blurry).count
        try db.query("SELECT type,COUNT(*) FROM groups WHERE id NOT IN (SELECT group_id FROM reviewed_groups) GROUP BY type") {
            if let t = $0.string(0).flatMap(GroupType.init(rawValue:)) { s.groupCounts[t] = $0.int(1) }
        }
        let extras = try db.query("""
        SELECT DISTINCT \(Self.assetColumns) FROM group_members m JOIN groups g ON g.id=m.group_id JOIN assets a ON a.id=m.asset_id
        WHERE g.type IN ('exact','near') AND g.keep_id IS NOT NULL AND a.id<>g.keep_id AND g.id NOT IN (SELECT group_id FROM reviewed_groups)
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
            for t in ["group_members", "groups", "reviewed_groups", "decisions", "corrections", "analysis", "assets", "sessions", "deletions"] { try db.run("DELETE FROM \(t)") }
        }
        try db.execute("VACUUM")
    }
}
