import Foundation

/// Reasons an asset must never be selected by the app on its own.
public enum Protection: String, Sendable, CaseIterable, Hashable {
    case favorite, hidden, recent, notDeletable

    public var explanation: String {
        switch self {
        case .favorite: return "Favorite"
        case .hidden: return "Hidden"
        case .recent: return "Taken recently"
        case .notDeletable: return "Can’t be deleted from this iPhone"
        }
    }
}

public struct ProtectionPolicy: Sendable {
    public var recentDays: Int
    public init(recentDays: Int = 30) { self.recentDays = recentDays }

    public func protections(for asset: PhotoAssetRecord, now: Date = Date()) -> [Protection] {
        var out: [Protection] = []
        if asset.isFavorite { out.append(.favorite) }
        if asset.isHidden { out.append(.hidden) }
        // No date means we cannot rule out that it is recent.
        if asset.creationDate.map({ now.timeIntervalSince($0) < Double(recentDays) * 86_400 }) ?? true { out.append(.recent) }
        if !asset.canDelete { out.append(.notDeletable) }
        return out
    }

    /// What "Keep Recommended" selects. The recommended photo and protected ones are always left out,
    /// so at least one copy stays. Groups PhotoWise is not sure of get nothing: those marks take a tap on each photo.
    public func suggestedSelection(in group: ReviewGroup, now: Date = Date()) -> [String] {
        guard group.group.level >= .high, let keep = group.group.recommendedKeepIdentifier, group.items.contains(where: { $0.id == keep }) else { return [] }
        return group.items.filter { $0.id != keep && protections(for: $0.asset, now: now).isEmpty }.map(\.id)
    }
}

public enum Recommender {
    public struct Candidate: Sendable {
        public var asset: PhotoAssetRecord
        public var quality: QualityReport?
        public var faceQuality: Double?
        public init(asset: PhotoAssetRecord, quality: QualityReport?, faceQuality: Double?) {
            self.asset = asset
            self.quality = quality
            self.faceQuality = faceQuality
        }
    }

    public static func recommend(type: GroupType, _ candidates: [Candidate]) -> (id: String, reasons: [String])? {
        guard let first = candidates.first else { return nil }
        guard candidates.count > 1 else { return (first.asset.id, []) }

        func pixels(_ c: Candidate) -> Int { c.asset.pixelWidth * c.asset.pixelHeight }
        func score(_ c: Candidate) -> Double {
            var s = 0.0
            // What the owner did to a photo outranks anything measured from its pixels.
            if c.asset.isFavorite { s += 10_000 }
            if c.asset.isEdited { s += 3_000 }
            if !c.asset.canDelete { s += 5_000 }
            switch type {
            case .exact:
                break
            case .near:
                let maxPixels = Double(candidates.map(pixels).max() ?? 1), maxSize = Double(candidates.map(\.asset.fileSize).max() ?? 1)
                s += 100 * Double(pixels(c)) / max(maxPixels, 1)
                s += 40 * Double(c.asset.fileSize) / max(maxSize, 1)
                if c.asset.traits.contains(.savedFromElsewhere) { s -= 30 }
                if c.asset.traits.contains(.livePhoto) || c.asset.traits.contains(.raw) { s += 20 }
            case .burst, .similar:
                s += Double(c.quality?.sharpness ?? 40) * 0.5
                s += Double(c.quality?.exposure ?? 50) * 0.2
                s += (c.faceQuality ?? 0) * 40
                s += min(c.asset.megapixels, 12)
            }
            return s
        }
        func date(_ c: Candidate) -> Date { c.asset.creationDate ?? .distantFuture }
        let best = candidates.max { a, b in
            let sa = score(a), sb = score(b)
            if sa != sb { return sa < sb }
            if date(a) != date(b) { return date(a) > date(b) }
            return a.asset.id > b.asset.id
        }!

        let others = candidates.filter { $0.asset.id != best.asset.id }
        var reasons: [String] = []
        if best.asset.isFavorite { reasons.append("Marked as a favorite") }
        if best.asset.isEdited { reasons.append("Has your edits") }
        if type == .exact {
            reasons.append("All files are identical, so any copy will do")
            if let d = best.asset.creationDate, others.contains(where: { ($0.asset.creationDate ?? .distantFuture) > d }) { reasons.append("Earliest copy") }
        } else {
            if others.contains(where: { pixels($0) < pixels(best) }), others.allSatisfy({ pixels($0) <= pixels(best) }) {
                reasons.append("Highest resolution, \(best.asset.pixelWidth) × \(best.asset.pixelHeight)")
            }
            if type == .near {
                if best.asset.isFileSizeExact, others.allSatisfy({ $0.asset.isFileSizeExact && $0.asset.fileSize < best.asset.fileSize }) {
                    reasons.append("Largest file, so the least compressed")
                }
                if !best.asset.traits.contains(.savedFromElsewhere), others.contains(where: { $0.asset.traits.contains(.savedFromElsewhere) }) {
                    reasons.append("Looks like the camera original")
                }
            } else {
                if let s = best.quality?.sharpness, others.allSatisfy({ ($0.quality?.sharpness ?? 101) < s }) {
                    reasons.append("Sharpest of \(candidates.count), \(s)/100")
                }
                if let f = best.faceQuality, others.contains(where: { $0.faceQuality != nil }), others.allSatisfy({ ($0.faceQuality ?? 0) < f }) {
                    reasons.append("Best face capture")
                }
                if let e = best.quality?.exposure, others.allSatisfy({ ($0.quality?.exposure ?? 101) < e }) {
                    reasons.append("Best exposure, \(e)/100")
                }
            }
        }
        if type == .near, candidates.dropFirst().allSatisfy({ GroupingEngine.haveSameFileFacts($0.asset, first.asset) }) {
            reasons = reasons.filter { !$0.hasPrefix("Highest") && !$0.hasPrefix("Largest") }
            reasons.append("Same dimensions and file size, but the originals are not on this iPhone, so they could not be compared byte for byte")
        }
        if reasons.isEmpty { reasons.append("Very close call. Pick whichever you prefer") }
        return (best.asset.id, reasons)
    }
}
