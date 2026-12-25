import Foundation
import XCTest
@testable import PhotoWiseCore

// Synthetic images and libraries only. No real photos are used as fixtures.

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state &* 0x2545F4914F6CDD1D
    }
}

enum Synthetic {
    /// A scene made of random soft gradients and hard-edged shapes. Same seed, same scene, at any size.
    static func scene(_ seed: UInt64, width: Int = 192, height: Int = 144, detail: Double = 14) -> LumaImage {
        var r = SeededRandom(seed)
        func u() -> Double { Double.random(in: 0..<1, using: &r) }
        let waves = (0..<4).map { _ in (u() * 7, u() * 7, u() * 6.28, 12 + u() * 22) }
        let boxes = (0..<9).map { _ in (u(), u(), 0.06 + u() * 0.3, 0.06 + u() * 0.3, u() * 160 - 80) }
        var px = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let nx = Double(x) / Double(width), ny = Double(y) / Double(height)
                var v = 125.0
                for w in waves { v += sin(nx * w.0 + ny * w.1 + w.2) * w.3 }
                for b in boxes where nx > b.0 && nx < b.0 + b.2 && ny > b.1 && ny < b.1 + b.3 { v += b.4 }
                if detail > 0 { v += sin(nx * 260) * sin(ny * 210) * detail }
                px[y * width + x] = UInt8(max(0, min(255, v)))
            }
        }
        return LumaImage(width: width, height: height, pixels: px)!
    }

    static func map(_ i: LumaImage, _ f: (Double) -> Double) -> LumaImage {
        LumaImage(width: i.width, height: i.height, pixels: i.pixels.map { UInt8(max(0, min(255, f(Double($0))))) })!
    }

    static func blurred(_ i: LumaImage, radius: Int) -> LumaImage {
        var src = i.pixels.map(Double.init)
        for _ in 0..<2 {
            for horizontal in [true, false] {
                var out = src
                for y in 0..<i.height {
                    for x in 0..<i.width {
                        var s = 0.0, n = 0.0
                        for d in -radius...radius {
                            let xx = horizontal ? x + d : x, yy = horizontal ? y : y + d
                            if xx >= 0, xx < i.width, yy >= 0, yy < i.height { s += src[yy * i.width + xx]; n += 1 }
                        }
                        out[y * i.width + x] = s / n
                    }
                }
                src = out
            }
        }
        return LumaImage(width: i.width, height: i.height, pixels: src.map { UInt8($0) })!
    }

    /// Unit-ish vector near a seed's direction; `drift` controls how far.
    static func vector(_ seed: UInt64, drift: Float = 0, variant: UInt64 = 0, length: Int = 768) -> FeatureVector {
        var a = SeededRandom(seed &+ 1), b = SeededRandom(seed &* 31 &+ variant &+ 7)
        return FeatureVector((0..<length).map { _ in Float.random(in: -1...1, using: &a) + drift * Float.random(in: -1...1, using: &b) })!
    }
}

let day0 = Date(timeIntervalSince1970: 1_700_000_000)

func makeAsset(_ id: String, at offset: TimeInterval = 0, kind: MediaKind = .image, width: Int = 4032, height: Int = 3024,
               size: Int64 = 3_000_000, exact: Bool = true, favorite: Bool = false, hidden: Bool = false,
               traits: AssetTraits = [.deletable], burst: String? = nil, duration: Double = 0) -> PhotoAssetRecord {
    PhotoAssetRecord(id: id, kind: kind, creationDate: day0 + offset, modificationDate: day0 + offset, pixelWidth: width, pixelHeight: height,
                     duration: duration, fileSize: size, isFileSizeExact: exact, isFavorite: favorite, isHidden: hidden, traits: traits, burstIdentifier: burst)
}

func makeRow(_ asset: PhotoAssetRecord, image: LumaImage? = nil, feature: FeatureVector? = nil, hash: String? = nil, quality: QualityReport? = nil) -> GroupingRow {
    GroupingRow(asset: asset, analysis: ImageAnalysisRecord(
        assetIdentifier: asset.id, perceptualHash: image.map(PerceptualHash.dct), differenceHash: image.map(PerceptualHash.difference),
        hashIsReliable: image.map(PerceptualHash.isInformative) ?? false, featurePrint: feature, quality: quality), contentHash: hash)
}

/// An in-memory stand-in for the Photos library.
actor FakeLibrary: AssetLibrary {
    var assets: [String: PhotoAssetRecord]
    var level: LibraryAccess = .full
    var undeletable = Set<String>()
    var userCancels = false
    var failEnumerationAfter: Int?
    var detailCalls = 0
    var deleteCalls = 0

    init(_ list: [PhotoAssetRecord]) { assets = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }) }
    func set(_ change: @Sendable (isolated FakeLibrary) -> Void) { change(self) }

    func access() -> LibraryAccess { level }
    func enumerate(batchSize: Int, _ body: @Sendable ([PhotoAssetRecord]) async throws -> Void) async throws {
        let all = assets.values.sorted { $0.id < $1.id }
        var sent = 0
        for chunk in all.chunked(batchSize) {
            if let limit = failEnumerationAfter, sent >= limit { throw CocoaError(.fileReadUnknown) }
            try await body(chunk)
            sent += chunk.count
        }
    }
    func details(for list: [PhotoAssetRecord]) -> [PhotoAssetRecord] { detailCalls += list.count; return list }
    func existing(_ ids: [String]) -> [String: PhotoAssetRecord] {
        level.canRead ? Dictionary(uniqueKeysWithValues: ids.compactMap { id in assets[id].map { (id, $0) } }) : [:]
    }
    func delete(_ ids: [String]) throws {
        deleteCalls += 1
        if userCancels { throw DeletionError.cancelledByUser }
        for id in ids where !undeletable.contains(id) { assets[id] = nil }
        if ids.contains(where: undeletable.contains) { throw CocoaError(.fileWriteNoPermission) }
    }
}

/// Runs the real hashing and quality code on synthetic scenes. `scene` picks the picture for each asset.
final class SyntheticAnalyzer: AssetAnalyzer, @unchecked Sendable {
    let scene: @Sendable (PhotoAssetRecord) throws -> (image: LumaImage, feature: FeatureVector?)
    let bytes: @Sendable (PhotoAssetRecord) -> String?
    let delay: UInt64
    var makesPrints = false
    func producesFeaturePrints() async -> Bool { makesPrints }
    private let lock = NSLock()
    private var active = 0
    private(set) var peak = 0
    private(set) var analyzed: [String] = []

    init(delay: UInt64 = 0, bytes: @escaping @Sendable (PhotoAssetRecord) -> String? = { $0.id },
         scene: @escaping @Sendable (PhotoAssetRecord) throws -> (image: LumaImage, feature: FeatureVector?)) {
        self.scene = scene
        self.bytes = bytes
        self.delay = delay
    }

    private func enter(_ id: String) { lock.withLock { active += 1; peak = max(peak, active); analyzed.append(id) } }
    private func leave() { lock.withLock { active -= 1 } }
    var count: Int { lock.withLock { analyzed.count } }

    func analyze(_ asset: PhotoAssetRecord, classify: Bool) async throws -> (record: ImageAnalysisRecord, isCloudOnly: Bool?) {
        enter(asset.id)
        defer { leave() }
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        let s = try scene(asset)
        return (ImageAnalysisRecord(
            assetIdentifier: asset.id, perceptualHash: PerceptualHash.dct(s.image), differenceHash: PerceptualHash.difference(s.image),
            hashIsReliable: PerceptualHash.isInformative(s.image), featurePrint: s.feature,
            quality: asset.kind == .image ? QualityEngine.analyze(s.image, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight) : nil,
            category: classify ? CategoryRules.classify(asset: asset, labels: [:], faceCount: 0, text: nil) : nil,
            thumbprint: Thumbprint(s.image)), false)
    }
    func contentHash(of asset: PhotoAssetRecord) async throws -> String? { bytes(asset).map { ContentDigest.hex(of: Data($0.utf8)) } }
}
