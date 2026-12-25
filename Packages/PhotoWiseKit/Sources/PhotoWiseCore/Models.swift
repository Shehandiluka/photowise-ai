import Foundation

// MARK: - Assets

public enum MediaKind: Int, Sendable, Codable, CaseIterable {
    case image = 1
    case video = 2
}

public enum ScanStatus: Int, Sendable, Codable {
    case pending = 0
    case analyzed = 1
    case skipped = 2
}

/// Why an asset could not be analysed. Surfaced to the user; never swallowed.
public enum SkipReason: String, Sendable, Codable, CaseIterable {
    case cloudOnly
    case missing
    case undecodable
    case timedOut

    public var explanation: String {
        switch self {
        case .cloudOnly: return "In iCloud, and no preview could be loaded. Nothing is wrong with it"
        case .missing: return "No longer available in the photo library"
        case .undecodable: return "The preview could not be read"
        case .timedOut: return "Photos did not return a preview in time"
        }
    }
}

/// One photo or video. Holds metadata only, never pixels, file names or locations.
public struct PhotoAssetRecord: Sendable, Identifiable, Hashable {
    public var id: String
    public var kind: MediaKind
    public var creationDate: Date?
    public var modificationDate: Date?
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var duration: Double
    public var fileSize: Int64
    /// True when the size was reported by the photo library, false when it was estimated from dimensions.
    public var isFileSizeExact: Bool
    public var isFavorite: Bool
    public var isHidden: Bool
    public var traits: AssetTraits
    public var burstIdentifier: String?
    public var isCloudOnly: Bool?
    public var scanStatus: ScanStatus
    public var skipReason: SkipReason?
    public var lastAnalyzedAt: Date?

    public init(
        id: String, kind: MediaKind, creationDate: Date?, modificationDate: Date? = nil,
        pixelWidth: Int, pixelHeight: Int, duration: Double = 0,
        fileSize: Int64 = 0, isFileSizeExact: Bool = false,
        isFavorite: Bool = false, isHidden: Bool = false, traits: AssetTraits = [.deletable],
        burstIdentifier: String? = nil, isCloudOnly: Bool? = nil,
        scanStatus: ScanStatus = .pending, skipReason: SkipReason? = nil, lastAnalyzedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        self.fileSize = fileSize
        self.isFileSizeExact = isFileSizeExact
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.traits = traits
        self.burstIdentifier = burstIdentifier
        self.isCloudOnly = isCloudOnly
        self.scanStatus = scanStatus
        self.skipReason = skipReason
        self.lastAnalyzedAt = lastAnalyzedAt
    }

    public var megapixels: Double { Double(pixelWidth * pixelHeight) / 1_000_000 }
    public var aspectRatio: Double { pixelHeight > 0 ? Double(pixelWidth) / Double(pixelHeight) : 0 }
    public var isScreenshot: Bool { traits.contains(.screenshot) }
    public var isScreenRecording: Bool { traits.contains(.screenRecording) }
    public var isEdited: Bool { traits.contains(.edited) }
    public var canDelete: Bool { traits.contains(.deletable) }

    /// Megabits per second, when both the size and duration are known.
    public var bitrateMbps: Double? {
        guard kind == .video, isFileSizeExact, duration > 0.5 else { return nil }
        return Double(fileSize) * 8 / duration / 1_000_000
    }

    /// A rough size for when the library does not report one. Always labelled as an estimate in the UI.
    public static func estimatedFileSize(kind: MediaKind, width: Int, height: Int, duration: Double) -> Int64 {
        let pixels = Double(width * height)
        switch kind {
        case .image: return Int64(pixels * 0.2)
        case .video: return Int64(pixels * 30 * 0.07 / 8 * max(duration, 0))
        }
    }
}

public struct AssetTraits: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let screenshot = AssetTraits(rawValue: 1 << 0)
    public static let livePhoto = AssetTraits(rawValue: 1 << 1)
    public static let raw = AssetTraits(rawValue: 1 << 2)
    public static let screenRecording = AssetTraits(rawValue: 1 << 3)
    public static let edited = AssetTraits(rawValue: 1 << 4)
    public static let deletable = AssetTraits(rawValue: 1 << 5)
    /// The file looks like it was saved from another app or the web rather than shot on a camera.
    public static let savedFromElsewhere = AssetTraits(rawValue: 1 << 6)
}

// MARK: - Analysis

public enum PhotoCategory: String, Sendable, Codable, CaseIterable, Identifiable {
    case screenshot, document, receipt, meme, downloaded, travel, food, nature, people, pets, other
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenshot: return "Screenshots"
        case .document: return "Documents"
        case .receipt: return "Receipts"
        case .meme: return "Memes"
        case .downloaded: return "Downloaded"
        case .travel: return "Travel"
        case .food: return "Food"
        case .nature: return "Nature"
        case .people: return "People"
        case .pets: return "Pets"
        case .other: return "Other"
        }
    }
}

public struct ImageAnalysisRecord: Sendable, Hashable {
    /// Bump when an algorithm changes so existing results are recomputed.
    public static let currentVersion = 3

    public var assetIdentifier: String
    public var perceptualHash: UInt64?
    public var differenceHash: UInt64?
    /// False for near-blank images, where perceptual hashes carry no information.
    public var hashIsReliable: Bool
    public var featurePrint: FeatureVector?
    public var quality: QualityReport?
    /// 0...1 from Vision's face capture quality; nil when no face was found.
    public var faceQuality: Double?
    public var category: PhotoCategory?
    /// Long edge in pixels of the preview that was analysed. Small ones hide the differences between photos.
    public var previewEdge: Int?
    /// Kept in its own table and read only when two pictures have to be told apart.
    public var thumbprint: Thumbprint?
    public var analysisVersion: Int

    public init(
        assetIdentifier: String, perceptualHash: UInt64? = nil, differenceHash: UInt64? = nil,
        hashIsReliable: Bool = true, featurePrint: FeatureVector? = nil, quality: QualityReport? = nil,
        faceQuality: Double? = nil, category: PhotoCategory? = nil, previewEdge: Int? = nil, thumbprint: Thumbprint? = nil,
        analysisVersion: Int = ImageAnalysisRecord.currentVersion
    ) {
        self.assetIdentifier = assetIdentifier
        self.perceptualHash = perceptualHash
        self.differenceHash = differenceHash
        self.hashIsReliable = hashIsReliable
        self.featurePrint = featurePrint
        self.quality = quality
        self.faceQuality = faceQuality
        self.category = category
        self.previewEdge = previewEdge
        self.thumbprint = thumbprint
        self.analysisVersion = analysisVersion
    }
}

// MARK: - Groups

public enum GroupType: String, Sendable, Codable, CaseIterable, Identifiable {
    case exact, near, burst, similar
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .exact: return "Exact duplicates"
        case .near: return "Near duplicates"
        case .burst: return "Bursts"
        case .similar: return "Similar photos"
        }
    }

    /// Only true copies count towards potential savings. Similar shots are a matter of taste.
    public var countsAsDuplicate: Bool { self == .exact || self == .near }
}

public struct GroupMember: Sendable, Hashable, Identifiable {
    public var id: String { assetIdentifier }
    public var assetIdentifier: String
    /// 0...1, relative to the group's anchor photo. 1 means identical bytes.
    public var similarity: Double
    public init(assetIdentifier: String, similarity: Double) {
        self.assetIdentifier = assetIdentifier
        self.similarity = similarity
    }
}

public struct DuplicateGroup: Sendable, Hashable, Identifiable {
    public var id: String
    public var type: GroupType
    public var members: [GroupMember]
    public var confidence: Double
    public var recommendedKeepIdentifier: String?
    public var reasons: [String]
    public var level: MatchConfidence
    public var kind: MediaKind

    public init(type: GroupType, members: [GroupMember], confidence: Double, level: MatchConfidence = .high, kind: MediaKind = .image,
                recommendedKeepIdentifier: String? = nil, reasons: [String] = []) {
        self.type = type
        self.members = members
        self.confidence = confidence
        self.recommendedKeepIdentifier = recommendedKeepIdentifier
        self.reasons = reasons
        self.level = level
        self.kind = kind
        // Derived from the membership, so a review decision stops applying once the group changes.
        self.id = type.rawValue + "-" + ContentDigest.hex(of: Data(members.map(\.assetIdentifier).sorted().joined(separator: "|").utf8)).prefix(24)
    }

    public var assetIdentifiers: [String] { members.map(\.assetIdentifier) }
}

/// A group joined with everything the review screen needs.
public struct ReviewGroup: Sendable, Identifiable, Hashable {
    public var group: DuplicateGroup
    public var items: [ReviewItem]
    public var id: String { group.id }
    public init(group: DuplicateGroup, items: [ReviewItem]) {
        self.group = group
        self.items = items
    }
    public var recommended: ReviewItem? { items.first { $0.id == group.recommendedKeepIdentifier } }
}

public struct ReviewItem: Sendable, Identifiable, Hashable {
    public var asset: PhotoAssetRecord
    public var quality: QualityReport?
    public var similarity: Double
    public var id: String { asset.id }
    public init(asset: PhotoAssetRecord, quality: QualityReport?, similarity: Double) {
        self.asset = asset
        self.quality = quality
        self.similarity = similarity
    }
}

// MARK: - Decisions & sessions

public enum Decision: String, Sendable, Codable {
    case keep
    case selectedForDeletion
}

public struct UserDecision: Sendable, Hashable {
    public var assetIdentifier: String
    public var decision: Decision
    public var decisionDate: Date
}

public enum ScanSessionStatus: String, Sendable, Codable {
    case running, paused, completed, partial, cancelled, failed, interrupted
}

public struct ScanSession: Sendable, Identifiable, Hashable {
    public var id: String
    public var startDate: Date
    public var completionDate: Date?
    public var scannedCount: Int
    public var skippedCount: Int
    public var errorCount: Int
    public var status: ScanSessionStatus

    public init(id: String = UUID().uuidString, startDate: Date, completionDate: Date? = nil,
                scannedCount: Int = 0, skippedCount: Int = 0, errorCount: Int = 0, status: ScanSessionStatus = .running) {
        self.id = id
        self.startDate = startDate
        self.completionDate = completionDate
        self.scannedCount = scannedCount
        self.skippedCount = skippedCount
        self.errorCount = errorCount
        self.status = status
    }
}
