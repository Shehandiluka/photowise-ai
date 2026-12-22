import Foundation

public struct GroupingSettings: Sendable, Hashable {
    /// Maximum pHash distance for near duplicates. Up to 7 is guaranteed complete by the 8-band index.
    public var nearHashDistance: Int
    /// Maximum feature-print distance for similar photos.
    public var similarDistance: Float
    /// Similar photos are looked for among shots taken within this many seconds of each other.
    public var similarWindow: TimeInterval
    public var maxNeighbors: Int
    public var burstGap: TimeInterval

    public init(nearHashDistance: Int = 6, similarDistance: Float = 0.5, similarWindow: TimeInterval = 3600,
                maxNeighbors: Int = 60, burstGap: TimeInterval = 2) {
        self.nearHashDistance = min(7, max(0, nearHashDistance))
        self.similarDistance = similarDistance
        self.similarWindow = similarWindow
        self.maxNeighbors = maxNeighbors
        self.burstGap = burstGap
    }

    public static let strict = GroupingSettings(nearHashDistance: 4, similarDistance: 0.35)
    public static let balanced = GroupingSettings()
    public static let relaxed = GroupingSettings(nearHashDistance: 7, similarDistance: 0.65)
}

public struct GroupingRow: Sendable {
    public var asset: PhotoAssetRecord
    public var analysis: ImageAnalysisRecord
    public var contentHash: String?
    public init(asset: PhotoAssetRecord, analysis: ImageAnalysisRecord, contentHash: String? = nil) {
        self.asset = asset
        self.analysis = analysis
        self.contentHash = contentHash
    }
}

/// Builds the four separate kinds of group. Members are always compared with the group's anchor rather than
/// with each other in a chain, so A≈B≈C can never pull unrelated A and C together.
public enum GroupingEngine {
    public static func buildGroups(_ input: [GroupingRow], settings: GroupingSettings = .balanced,
                                   isCancelled: () -> Bool = { false }) -> [DuplicateGroup] {
        let rows = input.sorted {
            let a = $0.asset.creationDate ?? .distantPast, b = $1.asset.creationDate ?? .distantPast
            return a == b ? $0.asset.id < $1.asset.id : a < b
        }
        var groups: [DuplicateGroup] = []
        // Once grouped, only the recommended photo goes on to the next, looser stage.
        var retired = [Bool](repeating: false, count: rows.count)

        func add(_ type: GroupType, _ members: [(index: Int, similarity: Double)]) {
            guard members.count > 1 else { return }
            let pick = Recommender.recommend(type: type, members.map {
                .init(asset: rows[$0.index].asset, quality: rows[$0.index].analysis.quality, faceQuality: rows[$0.index].analysis.faceQuality)
            })
            let confidence = members.map(\.similarity).min() ?? 0
            groups.append(DuplicateGroup(
                type: type,
                members: members.map { GroupMember(assetIdentifier: rows[$0.index].asset.id, similarity: $0.similarity) },
                confidence: confidence, recommendedKeepIdentifier: pick?.id, reasons: pick?.reasons ?? []
            ))
            for m in members where rows[m.index].asset.id != pick?.id { retired[m.index] = true }
        }

        exact(rows, add)
        if isCancelled() { return [] }
        near(rows, settings, retired: { retired[$0] }, isCancelled, add)
        if isCancelled() { return [] }
        bursts(rows, settings, retired: { retired[$0] }, add)
        if isCancelled() { return [] }
        similar(rows, settings, retired: { retired[$0] }, isCancelled, add)
        return isCancelled() ? [] : groups
    }

    private typealias Add = (GroupType, [(index: Int, similarity: Double)]) -> Void

    // MARK: Exact

    private static func exact(_ rows: [GroupingRow], _ add: Add) {
        var byHash: [String: [Int]] = [:]
        for (i, row) in rows.enumerated() { if let h = row.contentHash { byHash[h, default: []].append(i) } }
        for indices in byHash.values.filter({ $0.count > 1 }).sorted(by: { $0[0] < $1[0] }) {
            add(.exact, indices.map { ($0, 1) })
        }
    }

    // MARK: Near

    /// Two camera shots at different instants are two moments, however alike they look. Those belong to bursts
    /// or similar photos, not to duplicates. A true copy keeps the capture time of its original.
    static func areSeparateCaptures(_ a: PhotoAssetRecord, _ b: PhotoAssetRecord) -> Bool {
        if let burst = a.burstIdentifier, burst == b.burstIdentifier { return true }
        guard !a.traits.contains(.savedFromElsewhere), !b.traits.contains(.savedFromElsewhere),
              !a.isScreenshot, !b.isScreenshot, let da = a.creationDate, let db = b.creationDate else { return false }
        return abs(da.timeIntervalSince(db)) >= 0.02
    }

    static func isNearDuplicate(_ a: GroupingRow, _ b: GroupingRow, _ settings: GroupingSettings) -> Bool {
        guard a.asset.kind == b.asset.kind,
              let pa = a.analysis.perceptualHash, let pb = b.analysis.perceptualHash,
              let da = a.analysis.differenceHash, let db = b.analysis.differenceHash else { return false }
        // Two chat screenshots can differ only in small text a hash cannot see, so be far stricter there.
        let isText = a.asset.isScreenshot || b.asset.isScreenshot
        let limit = isText ? min(1, settings.nearHashDistance) : settings.nearHashDistance
        guard PerceptualHash.distance(pa, pb) <= limit, PerceptualHash.distance(da, db) <= (isText ? 1 : limit + 4) else { return false }
        let ra = a.asset.aspectRatio, rb = b.asset.aspectRatio
        guard ra > 0, rb > 0, max(ra, rb) / min(ra, rb) <= 1.03 else { return false }
        if a.asset.kind == .video {
            let longest = max(a.asset.duration, b.asset.duration)
            guard abs(a.asset.duration - b.asset.duration) <= max(0.5, longest * 0.01) else { return false }
        }
        if areSeparateCaptures(a.asset, b.asset) { return false }
        // A veto for hash collisions only. Unrelated photos measure about 1.1 apart; a tiny copy of the same photo can reach 0.5.
        if let fa = a.analysis.featurePrint, let fb = b.analysis.featurePrint, fa.values.count == fb.values.count,
           fa.distance(to: fb) > 0.8 { return false }
        return true
    }

    private static func near(_ rows: [GroupingRow], _ settings: GroupingSettings, retired: (Int) -> Bool, _ isCancelled: () -> Bool, _ add: Add) {
        // Pigeonhole: hashes at most 7 bits apart share at least one of 8 bytes, so only those are compared.
        var bands: [Int: [Int]] = [:]
        func keys(_ hash: UInt64, _ kind: MediaKind) -> [Int] {
            (0..<8).map { kind.rawValue << 16 | $0 << 8 | Int(hash >> UInt64($0 * 8) & 255) }
        }
        var eligible: [Int] = []
        for (i, row) in rows.enumerated() where !retired(i) && row.analysis.hashIsReliable {
            guard let h = row.analysis.perceptualHash else { continue }
            eligible.append(i)
            for k in keys(h, row.asset.kind) { bands[k, default: []].append(i) }
        }
        let hashes = rows.map { $0.analysis.perceptualHash ?? 0 }
        var used = [Bool](repeating: false, count: rows.count)
        for (n, i) in eligible.enumerated() where !used[i] {
            if n % 512 == 0 && isCancelled() { return }
            var members: [(index: Int, similarity: Double)] = [(i, 1)]
            for k in keys(hashes[i], rows[i].asset.kind) {
                for j in bands[k] ?? [] where j > i && !used[j] {
                    guard PerceptualHash.distance(hashes[i], hashes[j]) <= settings.nearHashDistance,
                          isNearDuplicate(rows[i], rows[j], settings) else { continue }
                    used[j] = true
                    members.append((j, 1 - Double(PerceptualHash.distance(hashes[i], hashes[j])) / 64))
                }
            }
            used[i] = true
            add(.near, members)
        }
    }

    // MARK: Bursts

    private static func looksAlike(_ a: GroupingRow, _ b: GroupingRow, _ settings: GroupingSettings) -> Double? {
        if let fa = a.analysis.featurePrint, let fb = b.analysis.featurePrint {
            let d = fa.distance(to: fb)
            return d <= settings.similarDistance ? Double(max(0, 1 - d / 1.4142)) : nil
        }
        if let pa = a.analysis.perceptualHash, let pb = b.analysis.perceptualHash, a.analysis.hashIsReliable, b.analysis.hashIsReliable {
            let d = PerceptualHash.distance(pa, pb)
            return d <= 14 ? 1 - Double(d) / 64 : nil
        }
        return nil
    }

    private static func bursts(_ rows: [GroupingRow], _ settings: GroupingSettings, retired: (Int) -> Bool, _ add: Add) {
        var used = Set<Int>()
        var byBurst: [String: [Int]] = [:]
        for (i, row) in rows.enumerated() where !retired(i) {
            if let b = row.asset.burstIdentifier { byBurst[b, default: []].append(i) }
        }
        for indices in byBurst.values.filter({ $0.count > 1 }).sorted(by: { $0[0] < $1[0] }) {
            used.formUnion(indices)
            add(.burst, indices.map { ($0, $0 == indices[0] ? 1 : looksAlike(rows[indices[0]], rows[$0], settings) ?? 0.5) })
        }

        // Rapid-fire shots without a burst identifier: three or more, each within the gap of the last.
        var run: [(index: Int, similarity: Double)] = []
        func flush() {
            if run.count >= 3 { add(.burst, run) }
            run = []
        }
        for (i, row) in rows.enumerated() {
            guard !retired(i), !used.contains(i), row.asset.kind == .image, !row.asset.isScreenshot,
                  !row.asset.traits.contains(.savedFromElsewhere), let date = row.asset.creationDate else { continue }
            if let last = run.last, let previous = rows[last.index].asset.creationDate,
               date.timeIntervalSince(previous) <= settings.burstGap,
               let s = looksAlike(rows[run[0].index], row, settings) {
                run.append((i, s))
            } else {
                flush()
                run = [(i, 1)]
            }
        }
        flush()
    }

    // MARK: Similar

    private static func similar(_ rows: [GroupingRow], _ settings: GroupingSettings, retired: (Int) -> Bool, _ isCancelled: () -> Bool, _ add: Add) {
        let eligible = rows.indices.filter {
            !retired($0) && !rows[$0].asset.isScreenshot && rows[$0].analysis.featurePrint != nil && rows[$0].asset.creationDate != nil
        }
        var used = [Bool](repeating: false, count: eligible.count)
        for a in eligible.indices where !used[a] {
            if a % 512 == 0 && isCancelled() { return }
            let anchor = rows[eligible[a]]
            var members: [(index: Int, similarity: Double)] = [(eligible[a], 1)]
            var b = a + 1
            while b < eligible.count, b - a <= settings.maxNeighbors {
                let other = rows[eligible[b]]
                if other.asset.creationDate!.timeIntervalSince(anchor.asset.creationDate!) > settings.similarWindow { break }
                if !used[b], other.asset.kind == anchor.asset.kind {
                    let d = anchor.analysis.featurePrint!.distance(to: other.analysis.featurePrint!)
                    if d <= settings.similarDistance {
                        used[b] = true
                        members.append((eligible[b], Double(max(0, 1 - d / 1.4142))))
                    }
                }
                b += 1
            }
            add(.similar, members)
        }
    }
}
