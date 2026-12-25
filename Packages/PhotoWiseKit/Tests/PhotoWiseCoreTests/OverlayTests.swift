import XCTest
@testable import PhotoWiseCore

/// Telling a copy from another shot of the same thing.
final class OverlayTests: XCTestCase {
    /// A scene with some large shapes. `shift` moves one of them, like a child turning between two shots.
    private func scene(_ seed: Int, w: Int = 512, h: Int = 384, shift: Double = 0) -> LumaImage {
        var px = [UInt8](repeating: 0, count: w * h)
        var r = seed &* 7919 &+ 13
        func next() -> Double { r = (r &* 1_103_515_245 &+ 12345) & 0x7FFF_FFFF; return Double(r % 1000) / 1000 }
        let blobs = (0..<14).map { i in (x: next() + (i == 3 ? shift : 0), y: next(), s: 0.05 + next() * 0.12, v: next() * 200 - 100) }
        for y in 0..<h { for x in 0..<w {
            let u = Double(x) / Double(w), v = Double(y) / Double(h)
            var s = 110 + 40 * u
            for b in blobs { let d = ((u - b.x) * (u - b.x) + (v - b.y) * (v - b.y)) / (b.s * b.s); if d < 1 { s += b.v * (1 - d) * 1.6 } }
            px[y * w + x] = UInt8(max(0, min(255, s)))
        } }
        return LumaImage(width: w, height: h, pixels: px)!
    }
    private func crop(_ i: LumaImage, _ share: Double) -> LumaImage {
        let x0 = Int(Double(i.width) * share / 2), y0 = Int(Double(i.height) * share / 2), w = i.width - 2 * x0, h = i.height - 2 * y0
        return LumaImage(width: w, height: h, pixels: (0..<h).flatMap { y in (0..<w).map { x in i.pixels[(y + y0) * i.width + x + x0] } })!
    }
    private func row(_ id: String, _ i: LumaImage, w: Int = 1600, h: Int = 1200, date: Double? = nil, size: Int64 = 1000, traits: AssetTraits = [.deletable, .savedFromElsewhere]) -> GroupingRow {
        GroupingRow(asset: PhotoAssetRecord(id: id, kind: .image, creationDate: date.map { Date(timeIntervalSince1970: $0) }, pixelWidth: w, pixelHeight: h, fileSize: size, isFileSizeExact: true, traits: traits),
                    analysis: ImageAnalysisRecord(assetIdentifier: id, perceptualHash: PerceptualHash.dct(i), differenceHash: PerceptualHash.difference(i), previewEdge: 512, thumbprint: Thumbprint(i)))
    }

    func testBrighterCopyIsTheSamePicture() throws {
        let a = scene(1), b = LumaImage(width: a.width, height: a.height, pixels: a.pixels.map { UInt8(min(255, Double($0) * 0.8 + 20)) })!
        let m = try XCTUnwrap(try XCTUnwrap(Thumbprint(a)).compare(try XCTUnwrap(Thumbprint(b))))
        XCTAssertTrue(m.isSamePicture, "\(m)")
    }

    func testCropsAreFoundWithTheirSize() throws {
        for (seed, share) in [(2, 0.1), (3, 0.2), (4, 0.3)] {
            let a = scene(seed), m = try XCTUnwrap(Thumbprint(a)!.findCrop(Thumbprint(crop(a, share))!))
            XCTAssertTrue(m.isCrop, "\(share) \(m)")
            XCTAssertEqual(m.scale, 1 - share, accuracy: 0.03)
        }
    }

    func testCaptionIsAStripAndDifferentPicturesAreNothing() throws {
        let a = scene(5)
        var px = a.pixels
        for y in 330..<384 { for x in 0..<512 { px[y * 512 + x] = 255 } }
        let m = try XCTUnwrap(Thumbprint(a)!.compare(Thumbprint(LumaImage(width: 512, height: 384, pixels: px)!)!))
        XCTAssertTrue(m.isCaptioned, "\(m)")
        for s in 10..<40 {
            if let m = Thumbprint(scene(s))!.compare(Thumbprint(scene(s + 100))!) { XCTAssertFalse(m.isNearlySame || m.isCaptioned) }
            if let m = Thumbprint(scene(s))!.findCrop(Thumbprint(scene(s + 100))!) { XCTAssertFalse(m.isCrop, "\(s) \(m)") }
        }
    }

    func testAMovedSubjectIsNeverMarkedInOneTap() throws {
        // As in a chat: no usable date, the same dimensions, one of the shapes moved.
        var checked = 0
        for s in 50..<80 {
            let one = scene(s), two = scene(s, shift: 0.09)
            // Some seeds move a shape that is all but invisible or outside the frame.
            guard zip(one.pixels, two.pixels).filter({ abs(Int($0) - Int($1)) > 40 }).count > one.pixels.count / 200 else { continue }
            checked += 1
            let a = row("a", one), b = row("b", two, size: 1010)
            if let level = GroupingEngine.copyLevel(a, b, .balanced) { XCTAssertLessThan(level, .high, "seed \(s)") }
        }
        XCTAssertGreaterThan(checked, 12)
    }

    func testFullSizeShotsAreNotCopiesWhateverTheirNames() {
        let i = scene(80)
        func shot(_ id: String, _ t: Double, _ size: Int64) -> GroupingRow { row(id, i, w: 4000, h: 3000, date: t, size: size) }
        XCTAssertNil(GroupingEngine.copyLevel(shot("a", 1000, 11_000_000), shot("b", 1002, 11_300_000), .balanced), "two shots seconds apart")
        XCTAssertNotNil(GroupingEngine.copyLevel(shot("a", 1000, 11_000_000), shot("b", 9000, 11_000_000), .balanced), "the same file saved twice")
        XCTAssertNotNil(GroupingEngine.copyLevel(shot("a", 1000, 11_000_000), row("c", i, w: 1600, h: 1200, date: 5000), .balanced), "a small copy from a chat")
    }

    func testAndroidCameraNames() {
        func elsewhere(_ n: String) -> Bool { CaptureHeuristics.looksSavedFromElsewhere(fileName: n, hasLocation: false, width: 4000, height: 3000, kind: .image) }
        for n in ["20220408_101530.jpg", "IMG20220408101530.jpg", "IMG_20220408_101530.jpg", "20220408_101530(0).jpg", "PXL_20220408_1.jpg"] { XCTAssertFalse(elsewhere(n), n) }
        for n in ["received_1234567890123456.jpg", "FB_IMG_1649400000000.jpg", "IMG-20220408-WA0001.jpg", "photo.jpg", "99999999_999999.jpg"] { XCTAssertTrue(elsewhere(n), n) }
    }

    func testAllPairsAgreesWithComparingOneByOne() {
        var v: [FeatureVector?] = []
        var r = 5
        for i in 0..<1500 { v.append(i % 97 == 0 ? nil : FeatureVector((0..<64).map { _ in r = (r &* 1_103_515_245 &+ 12345) & 0x7FFF_FFFF; return Float(r >> 8 % 200) / 1e6 - 4 })) }
        let found = Set(SimilaritySearch.pairs(v, within: 1.1).map { [$0.a, $0.b] })
        var expected = Set<[Int32]>(), close = Set<[Int32]>()
        for i in v.indices { for j in (i + 1)..<max(v.count, i + 1) { if let a = v[i], let b = v[j] { let d = a.distance(to: b); if d <= 1.0999 { expected.insert([Int32(i), Int32(j)]) }; if abs(d - 1.1) < 0.001 { close.insert([Int32(i), Int32(j)]) } } } }
        XCTAssertFalse(expected.isEmpty)
        XCTAssertTrue(expected.isSubset(of: found)); XCTAssertTrue(found.subtracting(expected).isSubset(of: close))
    }

    func testAnyDateJoinsAlikePhotosOnlyWhenAsked() {
        func at(_ id: String, _ t: Double, _ f: [Float]) -> GroupingRow {
            GroupingRow(asset: PhotoAssetRecord(id: id, kind: .image, creationDate: Date(timeIntervalSince1970: t), pixelWidth: 4000, pixelHeight: 3000, fileSize: Int64(t), isFileSizeExact: true),
                        analysis: ImageAnalysisRecord(assetIdentifier: id, hashIsReliable: false, featurePrint: FeatureVector(f)))
        }
        let rows = [at("a", 1_000_000, [1, 0, 0, 0.1]), at("b", 90_000_000, [1, 0, 0.1, 0]), at("c", 50_000_000, [0, 1, 0, 0])]
        XCTAssertTrue(GroupingEngine.buildGroups(rows).isEmpty)
        var s = GroupingSettings.balanced
        s.similarOnAnyDate = true
        let g = GroupingEngine.buildGroups(rows, settings: s)
        XCTAssertEqual(g.map { Set($0.assetIdentifiers) }, [["a", "b"]]); XCTAssertEqual(g.first?.level, .possible)
    }
}
