import Foundation

/// Hashes of frames spread over a video. One frame is not enough: many different clips open on the same view.
public struct VideoSignature: Sendable, Hashable {
    /// Where frames are taken, as shares of the length. The very start and end are often black.
    public static let positions: [Double] = [0.1, 0.3, 0.5, 0.7, 0.9]

    /// Nil for a frame that was missing or too plain to compare.
    public var frames: [UInt64?]
    public init(frames: [UInt64?]) { self.frames = frames }

    public init(images: [LumaImage?]) {
        frames = images.map { $0.flatMap { PerceptualHash.isInformative($0) ? PerceptualHash.dct($0) : nil } }
    }

    public var usableCount: Int { frames.filter { $0 != nil }.count }

    /// Distances of the frames both videos have.
    public func distances(to other: VideoSignature) -> [Int] {
        zip(frames, other.frames).compactMap { a, b in a.flatMap { x in b.map { PerceptualHash.distance(x, $0) } } }
    }

    /// Every comparable frame has to agree, and there must be at least three of them.
    public func matches(_ other: VideoSignature) -> Bool {
        let d = distances(to: other)
        return d.count >= 3 && d.allSatisfy { $0 <= 12 } && Double(d.reduce(0, +)) / Double(d.count) <= 7
    }

    public var data: Data {
        var out: [UInt8] = []
        for f in frames {
            out.append(f == nil ? 0 : 1)
            for i in 0..<8 { out.append(UInt8((f ?? 0) >> UInt64(i * 8) & 255)) }
        }
        return Data(out)
    }

    public init?(data: Data) {
        let b = [UInt8](data)
        guard !b.isEmpty, b.count % 9 == 0 else { return nil }
        var out: [UInt64?] = []
        for start in stride(from: 0, to: b.count, by: 9) {
            var hash: UInt64 = 0
            for i in 0..<8 { hash |= UInt64(b[start + 1 + i]) << UInt64(i * 8) }
            out.append(b[start] == 0 ? nil : hash)
        }
        frames = out
    }
}

/// How sure PhotoWise is that a group belongs together. Words, because a percentage reads like proof.
public enum MatchConfidence: Int, Sendable, Codable, CaseIterable, Comparable {
    case low = 1, possible, high, veryHigh
    /// Only for files compared byte for byte.
    case identical

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var title: String {
        switch self {
        case .identical: return "Identical files"
        case .veryHigh: return "Very high confidence"
        case .high: return "High confidence"
        case .possible: return "Possible match"
        case .low: return "Low confidence"
        }
    }

    public func explanation(for type: GroupType, isVideo: Bool) -> String {
        switch (self, type) {
        case (.identical, _): return "Every byte of the originals is the same."
        case (.veryHigh, _): return isVideo ? "Same length, and frames all through the video match." : "The same picture, perhaps resized or saved again."
        case (.high, .near): return isVideo ? "Same length, and frames all through the video are nearly the same." : "Almost certainly one picture, with small changes such as compression or light edits."
        case (.high, .burst): return "Taken within seconds of each other and nearly alike."
        case (.high, _): return "Taken close together and very alike, but still separate shots."
        case (.possible, .near) where !isVideo: return "They look like one picture, but one may be cropped, have something added, or be another shot. Look closely before deleting."
        case (.possible, .near): return "They look the same, but only small previews or the first frame could be compared. Look closely before deleting."
        case (.possible, _): return "The same scene, with visible differences."
        case (.low, _): return "They share a look, and may well be different moments."
        }
    }
}
