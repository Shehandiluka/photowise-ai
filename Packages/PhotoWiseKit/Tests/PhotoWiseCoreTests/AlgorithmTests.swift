import XCTest
@testable import PhotoWiseCore

final class HashTests: XCTestCase {
    func testSHA256KnownAnswers() {
        XCTAssertEqual(ContentDigest.hex(of: Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(ContentDigest.hex(of: Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        var streamed = ContentDigest()
        let bytes = Data((0..<1000).map { UInt8($0 % 251) })
        for i in stride(from: 0, to: 1000, by: 77) { streamed.update(bytes[i..<min(1000, i + 77)]) }
        XCTAssertEqual(streamed.finalize(), ContentDigest.hex(of: bytes))
    }

    func testHashSurvivesResizeBrightnessAndNoise() {
        for seed in UInt64(1)...25 {
            let base = Synthetic.scene(seed, width: 320, height: 240)
            let small = Synthetic.scene(seed, width: 200, height: 150)
            let brighter = Synthetic.map(base) { $0 * 0.92 + 12 }
            XCTAssertLessThanOrEqual(PerceptualHash.distance(PerceptualHash.dct(base), PerceptualHash.dct(small)), 6, "seed \(seed)")
            XCTAssertLessThanOrEqual(PerceptualHash.distance(PerceptualHash.dct(base), PerceptualHash.dct(brighter)), 4, "seed \(seed)")
        }
    }

    func testDifferentScenesAreFarApart() {
        let hashes = (1...60).map { PerceptualHash.dct(Synthetic.scene(UInt64($0) * 97)) }
        var closest = 64
        for i in hashes.indices { for j in 0..<i { closest = min(closest, PerceptualHash.distance(hashes[i], hashes[j])) } }
        XCTAssertGreaterThan(closest, 7)
    }

    func testBlankImagesAreNotInformative() {
        let blank = LumaImage(width: 64, height: 64, pixels: [UInt8](repeating: 250, count: 4096))!
        XCTAssertFalse(PerceptualHash.isInformative(blank))
        XCTAssertTrue(PerceptualHash.isInformative(Synthetic.scene(3)))
    }

    func testResampleKeepsMean() {
        let i = Synthetic.scene(5, width: 101, height: 77)
        let r = i.resampled(width: 32, height: 32)
        XCTAssertEqual(Double(r.reduce(0, +)) / 1024, i.meanAndDeviation.mean, accuracy: 0.5)
    }

    func testInvalidImageIsRejected() {
        XCTAssertNil(LumaImage(width: 0, height: 4, pixels: []))
        XCTAssertNil(LumaImage(width: 4, height: 4, pixels: [1, 2]))
    }
}

final class FeatureVectorTests: XCTestCase {
    func testQuantisedDistanceMatchesFloatDistance() {
        var r = SeededRandom(9)
        for _ in 0..<20 {
            let a = (0..<768).map { _ in Float.random(in: -1...1, using: &r) }
            let b = a.map { $0 + Float.random(in: -0.6...0.6, using: &r) }
            func unit(_ v: [Float]) -> [Float] { let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot(); return v.map { $0 / n } }
            let truth = zip(unit(a), unit(b)).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
            XCTAssertEqual(FeatureVector(a)!.distance(to: FeatureVector(b)!), truth, accuracy: 0.01)
        }
    }

    func testRoundTripAndMismatch() {
        let v = Synthetic.vector(4)
        XCTAssertEqual(FeatureVector(data: v.data), v)
        XCTAssertLessThan(v.distance(to: v), 0.05)
        XCTAssertEqual(v.distance(to: Synthetic.vector(4, length: 128)), .infinity)
        XCTAssertNil(FeatureVector([0, 0, 0]))
        XCTAssertNil(FeatureVector(data: Data([1, 2])))
    }
}

final class QualityTests: XCTestCase {
    private func report(_ i: LumaImage, w: Int = 4032, h: Int = 3024, judge: Bool = true) -> QualityReport {
        QualityEngine.analyze(i, pixelWidth: w, pixelHeight: h, canJudgeSharpness: judge)
    }
    private let sharp = Synthetic.scene(11, width: 512, height: 384)

    func testSharpnessFallsAsBlurGrows() {
        let scores = [0, 2, 5, 9].map { report($0 == 0 ? sharp : Synthetic.blurred(sharp, radius: $0)).sharpness! }
        XCTAssertEqual(scores, scores.sorted(by: >), "\(scores)")
        XCTAssertGreaterThan(scores[0], 60)
        XCTAssertFalse(report(sharp).has(.blurry))
        XCTAssertTrue(report(Synthetic.blurred(sharp, radius: 9)).has(.blurry))
    }

    func testPortraitWithSoftBackgroundIsNotBlurry() {
        let soft = Synthetic.blurred(sharp, radius: 9)
        var px = soft.pixels
        for y in 120..<264 { for x in 170..<342 { px[y * 512 + x] = sharp.pixels[y * 512 + x] } }
        XCTAssertFalse(report(LumaImage(width: 512, height: 384, pixels: px)!).has(.blurry))
    }

    func testExposureFindings() {
        XCTAssertTrue(report(Synthetic.map(sharp) { $0 * 0.12 }).has(.tooDark))
        XCTAssertTrue(report(Synthetic.map(sharp) { $0 * 0.5 + 200 }).has(.tooBright))
        XCTAssertGreaterThan(report(sharp).exposure, 85)
    }

    func testBlankFrameIsNotCalledBlurry() {
        let r = report(LumaImage(width: 64, height: 64, pixels: [UInt8](repeating: 128, count: 4096))!)
        XCTAssertNil(r.sharpness)
        XCTAssertTrue(r.has(.nearlyBlank))
        XCTAssertFalse(r.has(.blurry))
    }

    func testSmallPreviewGivesNoSharpnessVerdict() {
        let r = report(Synthetic.blurred(sharp, radius: 9), judge: false)
        XCTAssertNil(r.sharpness)
        XCTAssertTrue(r.has(.sharpnessUnknown))
        XCTAssertFalse(r.has(.blurry))
    }

    func testOneWeakMetricDoesNotMakeAPhotoPoor() {
        XCTAssertNotEqual(report(sharp, w: 640, h: 480).grade, .poor)
        XCTAssertEqual(report(sharp).grade, .excellent)
    }
}

final class CategoryTests: XCTestCase {
    private let photo = makeAsset("p"), saved = makeAsset("s", traits: [.deletable, .savedFromElsewhere])

    func testRules() {
        XCTAssertEqual(CategoryRules.classify(asset: makeAsset("x", traits: [.screenshot]), labels: ["food": 1], faceCount: 0, text: nil), .screenshot)
        XCTAssertEqual(CategoryRules.classify(asset: photo, labels: ["food": 0.9, "sky": 0.2], faceCount: 0, text: nil), .food)
        XCTAssertEqual(CategoryRules.classify(asset: photo, labels: ["dog": 0.8, "grass": 0.9], faceCount: 0, text: nil), .pets)
        XCTAssertEqual(CategoryRules.classify(asset: photo, labels: [:], faceCount: 2, text: nil), .people)
        XCTAssertEqual(CategoryRules.classify(asset: photo, labels: ["sky": 0.3], faceCount: 0, text: nil), .other)
        XCTAssertEqual(CategoryRules.classify(asset: saved, labels: [:], faceCount: 0, text: .init(words: 0, amounts: 0, receiptTerms: 0)), .downloaded)
        XCTAssertEqual(CategoryRules.classify(asset: saved, labels: ["dog": 0.8], faceCount: 0, text: .init(words: 9, amounts: 0, receiptTerms: 0)), .meme)
        // From a real library, where version 1 called all of these memes.
        let words = CategoryRules.TextSummary(words: 20, amounts: 0, receiptTerms: 0)
        XCTAssertEqual(CategoryRules.classify(asset: saved, labels: ["passport": 0.6, "document": 0.4], faceCount: 1, text: words), .document, "an ID page")
        XCTAssertEqual(CategoryRules.classify(asset: saved, labels: ["handwriting": 0.7], faceCount: 0, text: words), .document, "a handwritten note")
        XCTAssertNotEqual(CategoryRules.classify(asset: saved, labels: ["computer_monitor": 0.5], faceCount: 0, text: words), .meme, "a photo of a screen")
        XCTAssertNotEqual(CategoryRules.classify(asset: saved, labels: ["screenshot": 0.4, "people": 0.6], faceCount: 1, text: words), .meme, "part of a screenshot")
        XCTAssertNotEqual(CategoryRules.classify(asset: saved, labels: [:], faceCount: 0, text: .init(words: 30, amounts: 5, receiptTerms: 4)), .meme)
    }

    func testReceiptTextSignals() {
        let t = CategoryRules.TextSummary(lines: ["GREEN MARKET", "Rice 5kg  1,250.00", "Tea 340.50", "SUBTOTAL 1,590.50", "TOTAL: Rs.1,590.50", "Cash 2000.00"])
        XCTAssertGreaterThanOrEqual(t.amounts, 4)
        XCTAssertGreaterThanOrEqual(t.receiptTerms, 3)
        XCTAssertEqual(CategoryRules.classify(asset: photo, labels: ["document": 0.6], faceCount: 0, text: t), .receipt)
        XCTAssertFalse(CategoryRules.TextSummary.looksLikeAmount("v1.2.3"))
        XCTAssertFalse(CategoryRules.TextSummary.looksLikeAmount("hello.it"))
    }

    func testTextRecognitionOnlyWhenUseful() {
        XCTAssertFalse(CategoryRules.needsText(asset: photo, labels: ["food": 0.9], faceCount: 0))
        XCTAssertTrue(CategoryRules.needsText(asset: photo, labels: ["document": 0.5], faceCount: 0))
        XCTAssertFalse(CategoryRules.needsText(asset: makeAsset("x", traits: [.screenshot]), labels: ["document": 1], faceCount: 0))
    }
}

final class GroupingTests: XCTestCase {
    private func groups(_ rows: [GroupingRow], _ s: GroupingSettings = .balanced) -> [DuplicateGroup] { GroupingEngine.buildGroups(rows, settings: s) }
    private let saved: AssetTraits = [.deletable, .savedFromElsewhere]

    func testExactDuplicatesNeedMatchingBytes() {
        let i = Synthetic.scene(1)
        let g = groups([makeRow(makeAsset("a"), image: i, hash: "h1"), makeRow(makeAsset("b", at: 500), image: i, hash: "h1"), makeRow(makeAsset("c", at: 900), image: Synthetic.scene(2), hash: "h2")])
        XCTAssertEqual(g.count, 1)
        XCTAssertEqual(g[0].type, .exact)
        XCTAssertEqual(Set(g[0].assetIdentifiers), ["a", "b"])
        XCTAssertEqual(g[0].recommendedKeepIdentifier, "a", "the earliest copy")
        XCTAssertEqual(g[0].confidence, 1)
    }

    func testResavedCopyIsNearDuplicateAndOriginalIsKept() {
        let g = groups([
            makeRow(makeAsset("whatsapp", at: 90_000, width: 1600, height: 1200, size: 200_000, traits: saved), image: Synthetic.scene(7, width: 160, height: 120)),
            makeRow(makeAsset("original"), image: Synthetic.scene(7)),
        ])
        XCTAssertEqual(g.map(\.type), [.near])
        XCTAssertEqual(g[0].recommendedKeepIdentifier, "original")
        XCTAssertTrue(g[0].reasons.contains { $0.contains("Highest resolution") })
        XCTAssertTrue(g[0].reasons.contains("Looks like the camera original"))
    }

    func testTwoCameraShotsAreNeverCalledDuplicates() {
        let i = Synthetic.scene(8)
        let v = Synthetic.vector(8)
        let g = groups([makeRow(makeAsset("a"), image: i, feature: v), makeRow(makeAsset("b", at: 20), image: i, feature: v)])
        XCTAssertEqual(g.map(\.type), [.similar])
    }

    func testScreenshotsThatMerelyLookAlikeAreNotDuplicates() {
        let base = Synthetic.scene(9)
        var px = base.pixels
        for y in 40..<110 { for x in 30..<150 { px[y * 192 + x] = px[y * 192 + x] &+ 90 } }
        let shot: AssetTraits = [.deletable, .screenshot]
        XCTAssertTrue(groups([makeRow(makeAsset("a", traits: shot), image: base), makeRow(makeAsset("b", at: 5, traits: shot), image: LumaImage(width: 192, height: 144, pixels: px)!)]).isEmpty)
    }

    func testBlankImagesDoNotMatch() {
        let blank = LumaImage(width: 64, height: 64, pixels: [UInt8](repeating: 0, count: 4096))!
        XCTAssertTrue(groups((0..<5).map { makeRow(makeAsset("\($0)", at: Double($0) * 5000, traits: saved), image: blank) }).isEmpty)
    }

    func testDifferentAspectRatioIsNotADuplicate() {
        let i = Synthetic.scene(10)
        XCTAssertTrue(groups([makeRow(makeAsset("a", traits: saved), image: i), makeRow(makeAsset("b", width: 3024, height: 3024, traits: saved), image: i)]).isEmpty)
    }

    func testBurstsByIdentifierAndByTiming() {
        let i = Synthetic.scene(12)
        var rows = (0..<4).map { makeRow(makeAsset("id\($0)", at: Double($0) * 0.1, burst: "B"), image: i, feature: Synthetic.vector(12)) }
        rows += (0..<3).map { makeRow(makeAsset("t\($0)", at: 9000 + Double($0) * 1.2), image: Synthetic.scene(13), feature: Synthetic.vector(13, drift: 0.1, variant: UInt64($0))) }
        let g = groups(rows)
        XCTAssertEqual(g.filter { $0.type == .burst }.map { $0.members.count }.sorted(), [3, 4])
    }

    func testSimilarRespectsThresholdAndTimeWindow() {
        let a = makeRow(makeAsset("a"), feature: Synthetic.vector(20))
        let near = makeRow(makeAsset("b", at: 60), feature: Synthetic.vector(20, drift: 0.3))
        let other = makeRow(makeAsset("c", at: 90), feature: Synthetic.vector(21))
        let later = makeRow(makeAsset("d", at: 9000), feature: Synthetic.vector(20, drift: 0.3))
        let g = groups([a, near, other, later])
        XCTAssertEqual(g.count, 1)
        XCTAssertEqual(Set(g[0].assetIdentifiers), ["a", "b"])
        XCTAssertTrue(groups([a, near], GroupingSettings(similarDistance: 0.1)).isEmpty)
    }

    func testMembersMatchTheAnchorNotJustEachOther() {
        // A drifts step by step into something unrelated; the far end must not join A's group.
        let base = Synthetic.vector(30), far = Synthetic.vector(31)
        func mix(_ t: Float) -> FeatureVector {
            FeatureVector(zip(base.values, far.values).map { Float($0) * base.scale * (1 - t) + Float($1) * far.scale * t })!
        }
        let rows = (0...10).map { makeRow(makeAsset("\($0)", at: Double($0) * 30), feature: mix(Float($0) / 10)) }
        for g in groups(rows) {
            let v = g.assetIdentifiers.map { mix(Float(Int($0)!) / 10) }
            for x in v { XCTAssertLessThanOrEqual(v[0].distance(to: x), 0.5 + 0.02) }
        }
    }

    private func video(_ id: String, _ d: Double, frames: [UInt64]?, size: Int64 = 1, saved isSaved: Bool = true) -> GroupingRow {
        var r = makeRow(makeAsset(id, kind: .video, width: 1920, height: 1080, size: size, traits: isSaved ? saved : [.deletable], duration: d), image: Synthetic.scene(40))
        r.video = frames.map { VideoSignature(frames: $0) }
        return r
    }
    private func frames(_ seeds: [UInt64]) -> [UInt64] { seeds.map { PerceptualHash.dct(Synthetic.scene($0)) } }

    func testVideosNeedMatchingFramesThroughout() {
        let clip = frames([1, 2, 3, 4, 5])
        XCTAssertEqual(groups([video("a", 30, frames: clip, size: 9), video("b", 30.1, frames: clip)]).map(\.level), [.veryHigh])
        XCTAssertTrue(groups([video("a", 30, frames: clip), video("b", 44, frames: clip)]).filter { $0.type == .near }.isEmpty, "different lengths")
        // Same opening shot, then something else. One frame alone would have called these duplicates.
        XCTAssertTrue(groups([video("a", 30, frames: clip), video("b", 30, frames: frames([1, 2, 13, 14, 15]))]).isEmpty)
    }

    func testVideosWithoutFramesAreOnlyAPossibleMatch() {
        let g = groups([video("a", 30, frames: nil, size: 777), video("b", 30, frames: nil, size: 777)])
        XCTAssertEqual(g.map(\.level), [.possible])
        XCTAssertTrue(groups([video("a", 30, frames: nil, size: 777), video("b", 30, frames: nil, size: 778)]).isEmpty)
    }

    func testPlainFramesAreNotEvidence() {
        let s = VideoSignature(images: [Synthetic.scene(1), LumaImage(width: 8, height: 8, pixels: [UInt8](repeating: 0, count: 64)), nil, Synthetic.scene(2), nil])
        XCTAssertEqual(s.usableCount, 2)
        XCTAssertFalse(s.matches(s), "two frames are too few")
        XCTAssertEqual(VideoSignature(data: s.data), s)
    }

    func testTinyPreviewsDoNotMakeDuplicates() {
        func row(_ id: String, _ size: Int64, edge: Int?) -> GroupingRow {
            var r = makeRow(makeAsset(id, size: size, traits: saved), image: Synthetic.scene(41))
            r.analysis.previewEdge = edge
            return r
        }
        XCTAssertEqual(groups([row("a", 5, edge: 512), row("b", 6, edge: 512)]).count, 1)
        XCTAssertTrue(groups([row("a", 5, edge: 120), row("b", 6, edge: 120)]).isEmpty)
        let sameFacts = groups([row("a", 5, edge: 120), row("b", 5, edge: 120)])
        XCTAssertEqual(sameFacts.map(\.level), [.possible])
        XCTAssertTrue(sameFacts[0].reasons.contains { $0.contains("could not be compared byte for byte") })
    }

    func testFavoriteBeatsEveryMeasurement() {
        let i = Synthetic.scene(41)
        let g = groups([makeRow(makeAsset("big"), image: i), makeRow(makeAsset("fav", width: 2016, height: 1512, size: 500_000, favorite: true), image: i)])
        XCTAssertEqual(g[0].recommendedKeepIdentifier, "fav")
        XCTAssertEqual(g[0].reasons.first, "Marked as a favorite")
    }

    func testBandIndexMatchesBruteForce() {
        var r = SeededRandom(77)
        for _ in 0..<2000 {
            let a = UInt64.random(in: .min ... .max, using: &r)
            var b = a
            for _ in 0..<7 { b ^= 1 << UInt64.random(in: 0..<64, using: &r) }
            let sharesAByte = (0..<8).contains { band -> Bool in
                let shift = UInt64(band * 8)
                return (a >> shift) & 255 == (b >> shift) & 255
            }
            XCTAssertTrue(sharesAByte)
        }
    }

    func testCancelledGroupingReturnsNothing() {
        let i = Synthetic.scene(1)
        XCTAssertTrue(GroupingEngine.buildGroups([makeRow(makeAsset("a"), image: i, hash: "h"), makeRow(makeAsset("b"), image: i, hash: "h")], isCancelled: { true }).isEmpty)
    }
}

final class CaptureHeuristicsTests: XCTestCase {
    private func saved(_ name: String, loc: Bool = false, _ w: Int = 4032, _ h: Int = 3024, _ k: MediaKind = .image) -> Bool {
        CaptureHeuristics.looksSavedFromElsewhere(fileName: name, hasLocation: loc, width: w, height: h, kind: k)
    }
    func testNames() {
        XCTAssertFalse(saved("IMG_1234.HEIC"))
        XCTAssertFalse(saved("IMG_1234.JPG"))
        XCTAssertFalse(saved("anything.jpg", loc: true))
        XCTAssertTrue(saved("IMG_1234.JPG", 1600, 1200))
        XCTAssertTrue(saved("IMG-20240101-WA0001.jpg", 1600, 1200))
        XCTAssertTrue(saved("8D1B0C1E-1111.JPG"))
        XCTAssertFalse(saved("IMG_0042.MOV", 1920, 1080, .video))
        XCTAssertTrue(CaptureHeuristics.isScreenRecording(fileName: "RPReplay_Final1700.MP4"))
    }
}
