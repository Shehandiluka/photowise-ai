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
    /// Also groups alike photos that were not taken close together, but only the closest ones.
    public var similarOnAnyDate = false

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
    public var video: VideoSignature?
    public init(asset: PhotoAssetRecord, analysis: ImageAnalysisRecord, contentHash: String? = nil, video: VideoSignature? = nil) {
        self.video = video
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

        func add(_ type: GroupType, _ members: [(index: Int, similarity: Double)], _ level: MatchConfidence) {
            guard members.count > 1 else { return }
            let pick = Recommender.recommend(type: type, members.map {
                .init(asset: rows[$0.index].asset, quality: rows[$0.index].analysis.quality, faceQuality: rows[$0.index].analysis.faceQuality)
            })
            let confidence = members.map(\.similarity).min() ?? 0
            groups.append(DuplicateGroup(
                type: type,
                members: members.map { GroupMember(assetIdentifier: rows[$0.index].asset.id, similarity: $0.similarity) },
                confidence: confidence, level: level, kind: rows[members[0].index].asset.kind, recommendedKeepIdentifier: pick?.id, reasons: pick?.reasons ?? []
            ))
            for m in members where rows[m.index].asset.id != pick?.id { retired[m.index] = true }
        }

        exact(rows, add)
        if isCancelled() { return [] }
        // One comparison of everything with everything serves both the copies that hashes miss and similar photos of any date.
        let alike = SimilaritySearch.pairs(rows.map { $0.asset.kind == .image && !$0.asset.isScreenshot ? $0.analysis.featurePrint : nil }, within: copyDistance, isCancelled: isCancelled)
        if isCancelled() { return [] }
        near(rows, settings, alike, retired: { retired[$0] }, isCancelled, add)
        nearVideos(rows, retired: { retired[$0] }, add)
        if isCancelled() { return [] }
        bursts(rows, settings, retired: { retired[$0] }, add)
        if isCancelled() { return [] }
        similar(rows, settings, settings.similarOnAnyDate ? alike : [], retired: { retired[$0] }, isCancelled, add)
        return isCancelled() ? [] : groups
    }

    private typealias Add = (GroupType, [(index: Int, similarity: Double)], MatchConfidence) -> Void

    // MARK: Exact

    private static func exact(_ rows: [GroupingRow], _ add: Add) {
        var byHash: [String: [Int]] = [:]
        for (i, row) in rows.enumerated() { if let h = row.contentHash { byHash[h, default: []].append(i) } }
        for indices in byHash.values.filter({ $0.count > 1 }).sorted(by: { $0[0] < $1[0] }) {
            add(.exact, indices.map { ($0, 1) }, .identical)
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

    /// Two full-size photos of the same dimensions with different capture times and different files. No chat keeps that
    /// many pixels, so these are two shots from a camera, whatever their file names look like. On a real library, photos
    /// from an Android phone named 20220408_101530.jpg were taken for downloads, and different shots for copies.
    static func areFullSizeShots(_ a: PhotoAssetRecord, _ b: PhotoAssetRecord) -> Bool {
        guard a.kind == .image, b.kind == .image, !a.isScreenshot, !b.isScreenshot, let da = a.creationDate, let db = b.creationDate,
              max(a.pixelWidth, a.pixelHeight) >= 2560, max(b.pixelWidth, b.pixelHeight) >= 2560 else { return false }
        return abs(da.timeIntervalSince(db)) >= 0.02 && !haveSameFileFacts(a, b)
    }

    static func isDetailed(_ r: GroupingRow) -> Bool {
        guard let edge = r.analysis.previewEdge else { return true }
        return edge >= min(240, max(r.asset.pixelWidth, r.asset.pixelHeight) * 9 / 10)
    }

    /// Same dimensions and same reported size: very likely the same file, though its bytes were not compared.
    static func haveSameFileFacts(_ a: PhotoAssetRecord, _ b: PhotoAssetRecord) -> Bool {
        a.kind == b.kind && a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight && a.isFileSizeExact && b.isFileSizeExact && a.fileSize == b.fileSize && a.fileSize > 0
    }

    static func nearLevel(_ a: GroupingRow, _ b: GroupingRow) -> MatchConfidence {
        guard isDetailed(a), isDetailed(b), let pa = a.analysis.perceptualHash, let pb = b.analysis.perceptualHash else { return .possible }
        let look = a.analysis.featurePrint.flatMap { x in b.analysis.featurePrint.map { x.distance(to: $0) } }
        // Two files of the same dimensions but clearly different size may be two shots sent through the same chat, one
        // after the other. Hashes alone cannot rule that out, as the evaluation showed.
        if a.asset.pixelWidth == b.asset.pixelWidth, a.asset.pixelHeight == b.asset.pixelHeight, a.asset.isFileSizeExact, b.asset.isFileSizeExact,
           Double(abs(a.asset.fileSize - b.asset.fileSize)) > Double(max(a.asset.fileSize, b.asset.fileSize)) * 0.03, (look ?? 1) > 0.15 { return .possible }
        return PerceptualHash.distance(pa, pb) <= 2 && (look ?? 1) <= 0.2 ? .veryHigh : .high
    }

    // MARK: Near, videos

    /// Two videos are near duplicates only if their lengths and shapes agree and frames all through them match.
    /// Without readable frames, usually because the original is in iCloud, equal file facts give a "possible match".
    private static func nearVideos(_ rows: [GroupingRow], retired: (Int) -> Bool, _ add: Add) {
        let videos = rows.indices.filter { !retired($0) && rows[$0].asset.kind == .video && rows[$0].asset.duration > 0 }
            .sorted { (rows[$0].asset.duration, $0) < (rows[$1].asset.duration, $1) }
        var used = Set<Int>()
        for (n, i) in videos.enumerated() where !used.contains(i) {
            var members: [(index: Int, similarity: Double)] = [(i, 1)], level = MatchConfidence.veryHigh
            for j in videos[(n + 1)...] {
                guard rows[j].asset.duration - rows[i].asset.duration <= durationTolerance(rows[i].asset.duration) else { break }
                guard !used.contains(j), let l = videoLevel(rows[i], rows[j]) else { continue }
                used.insert(j)
                members.append((j, l == .veryHigh ? 0.98 : l == .high ? 0.9 : 0.7))
                level = min(level, l)
            }
            add(.near, members, level)
        }
    }

    static func durationTolerance(_ seconds: Double) -> Double { max(0.3, seconds * 0.005) }

    static func videoLevel(_ a: GroupingRow, _ b: GroupingRow) -> MatchConfidence? {
        let ra = a.asset.aspectRatio, rb = b.asset.aspectRatio
        guard ra > 0, rb > 0, max(ra, rb) / min(ra, rb) <= 1.03, !areSeparateCaptures(a.asset, b.asset) else { return nil }
        if let va = a.video, let vb = b.video, min(va.usableCount, vb.usableCount) >= 3 {
            guard va.matches(vb) else { return nil }
            let d = va.distances(to: vb)
            return d.count >= 4 && d.allSatisfy { $0 <= 5 } ? .veryHigh : .high
        }
        return haveSameFileFacts(a.asset, b.asset) ? .possible : nil
    }

    static func isNearDuplicate(_ a: GroupingRow, _ b: GroupingRow, _ settings: GroupingSettings) -> Bool {
        // Videos need more than one frame; see `nearVideos`.
        guard a.asset.kind == .image, b.asset.kind == .image,
              let pa = a.analysis.perceptualHash, let pb = b.analysis.perceptualHash,
              let da = a.analysis.differenceHash, let db = b.analysis.differenceHash else { return false }
        // Two chat screenshots can differ only in small text a hash cannot see, so be far stricter there.
        let isText = a.asset.isScreenshot || b.asset.isScreenshot
        let limit = isText ? min(1, settings.nearHashDistance) : settings.nearHashDistance
        guard PerceptualHash.distance(pa, pb) <= limit, PerceptualHash.distance(da, db) <= (isText ? 1 : limit + 4) else { return false }
        let ra = a.asset.aspectRatio, rb = b.asset.aspectRatio
        guard ra > 0, rb > 0, max(ra, rb) / min(ra, rb) <= 1.03 else { return false }
        // A tiny preview cannot tell two similar photos apart, so then the files themselves have to agree in size.
        if !(isDetailed(a) && isDetailed(b)), !haveSameFileFacts(a.asset, b.asset) { return false }
        if areSeparateCaptures(a.asset, b.asset) { return false }
        // A veto for hash collisions only. Unrelated photos measure about 1.1 apart; a tiny copy of the same photo can reach 0.5.
        if let fa = a.analysis.featurePrint, let fb = b.analysis.featurePrint, fa.values.count == fb.values.count,
           fa.distance(to: fb) > 0.8 { return false }
        return true
    }

    /// Largest Vision distance at which a cropped or captioned copy was seen. Every such pair is then laid over each other.
    static let copyDistance: Float = 0.6

    /// Whether two photos are one picture, and how sure that is. Nil if they are not.
    static func copyLevel(_ a: GroupingRow, _ b: GroupingRow, _ settings: GroupingSettings) -> MatchConfidence? {
        guard a.asset.kind == .image, b.asset.kind == .image, !areSeparateCaptures(a.asset, b.asset), !areFullSizeShots(a.asset, b.asset) else { return nil }
        let byHash = isNearDuplicate(a, b, settings)
        guard !a.asset.isScreenshot, !b.asset.isScreenshot, isDetailed(a), isDetailed(b), let ta = a.analysis.thumbprint, let tb = b.analysis.thumbprint else {
            return byHash ? nearLevel(a, b) : nil
        }
        if let m = ta.compare(tb) {
            if m.isSamePicture { return nearLevel(a, b) }
            if m.isNearlySame || m.isCaptioned { return .possible }
        }
        if let m = ta.findCrop(tb), m.isCrop { return .possible }
        return nil
    }

    private static func near(_ rows: [GroupingRow], _ settings: GroupingSettings, _ alike: [SimilaritySearch.Pair], retired: (Int) -> Bool, _ isCancelled: () -> Bool, _ add: Add) {
        // Pigeonhole: hashes at most 7 bits apart share at least one of 8 bytes, so only those are compared.
        var bands: [Int: [Int]] = [:]
        func keys(_ hash: UInt64) -> [Int] {
            (0..<8).map { $0 << 8 | Int(hash >> UInt64($0 * 8) & 255) }
        }
        var eligible: [Int] = []
        for (i, row) in rows.enumerated() where !retired(i) && row.asset.kind == .image && row.analysis.hashIsReliable {
            guard let h = row.analysis.perceptualHash else { continue }
            eligible.append(i)
            for k in keys(h) { bands[k, default: []].append(i) }
        }
        let hashes = rows.map { $0.analysis.perceptualHash ?? 0 }
        var looks: [Int: [Int]] = [:]
        for p in alike where !retired(Int(p.a)) && !retired(Int(p.b)) && rows[Int(p.a)].analysis.hashIsReliable && rows[Int(p.b)].analysis.hashIsReliable {
            looks[Int(p.a), default: []].append(Int(p.b))
        }
        var used = [Bool](repeating: false, count: rows.count)
        for (n, i) in eligible.enumerated() where !used[i] {
            if n % 512 == 0 && isCancelled() { return }
            var members: [(index: Int, similarity: Double)] = [(i, 1)], level = MatchConfidence.veryHigh
            var nearby = Set(looks[i] ?? [])
            for k in keys(hashes[i]) { for j in bands[k] ?? [] where j > i && PerceptualHash.distance(hashes[i], hashes[j]) <= settings.nearHashDistance { nearby.insert(j) } }
            for j in nearby.sorted() where !used[j] {
                guard let l = copyLevel(rows[i], rows[j], settings) else { continue }
                used[j] = true
                level = min(level, l)
                members.append((j, 1 - Double(PerceptualHash.distance(hashes[i], hashes[j])) / 64))
            }
            used[i] = true
            add(.near, members, level)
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
            add(.burst, indices.map { ($0, $0 == indices[0] ? 1 : looksAlike(rows[indices[0]], rows[$0], settings) ?? 0.5) }, .high)
        }

        // Rapid-fire shots without a burst identifier: three or more, each within the gap of the last.
        var run: [(index: Int, similarity: Double)] = []
        func flush() {
            if run.count >= 3 { add(.burst, run, .high) }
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

    /// Closest Vision distance that is trusted without the help of the time. Of 844,350 unrelated pairs, one came this close.
    static let anyDateDistance: Float = 0.4

    private static func similar(_ rows: [GroupingRow], _ settings: GroupingSettings, _ alike: [SimilaritySearch.Pair], retired: (Int) -> Bool, _ isCancelled: () -> Bool, _ add: Add) {
        let eligible = rows.indices.filter {
            !retired($0) && !rows[$0].asset.isScreenshot && rows[$0].analysis.featurePrint != nil && rows[$0].asset.creationDate != nil
        }
        var used = [Bool](repeating: false, count: eligible.count)
        var place: [Int: Int] = [:], distant: [Int: [(Int, Float)]] = [:]
        if !alike.isEmpty {
            for (n, i) in eligible.enumerated() { place[i] = n }
            for p in alike where p.distance <= anyDateDistance {
                if let a = place[Int(p.a)], let b = place[Int(p.b)] { distant[min(a, b), default: []].append((max(a, b), p.distance)) }
            }
        }
        for a in eligible.indices where !used[a] {
            if a % 512 == 0 && isCancelled() { return }
            let anchor = rows[eligible[a]]
            var members: [(index: Int, similarity: Double)] = [(eligible[a], 1)], worst: Float = 0
            var b = a + 1
            while b < eligible.count, b - a <= settings.maxNeighbors {
                let other = rows[eligible[b]]
                if other.asset.creationDate!.timeIntervalSince(anchor.asset.creationDate!) > settings.similarWindow { break }
                if !used[b], other.asset.kind == anchor.asset.kind {
                    let d = anchor.analysis.featurePrint!.distance(to: other.analysis.featurePrint!)
                    if d <= settings.similarDistance {
                        worst = max(worst, d)
                        used[b] = true
                        members.append((eligible[b], Double(max(0, 1 - d / 1.4142))))
                    }
                }
                b += 1
            }
            var isSpread = false
            for (b, d) in distant[a] ?? [] where !used[b] {
                worst = max(worst, d)
                used[b] = true
                isSpread = true
                members.append((eligible[b], Double(max(0, 1 - d / 1.4142))))
            }
            // One frame says little about a video, so similar videos never rate above low.
            add(.similar, members, anchor.asset.kind == .video ? .low : isSpread ? .possible : worst <= 0.25 ? .high : worst <= 0.4 ? .possible : .low)
        }
    }
}
