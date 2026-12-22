#if canImport(Vision)
import CoreGraphics
import CoreText
import ImageIO
import Vision
import XCTest
@testable import PhotoWiseCore
@testable import PhotoWiseMedia

/// Runs the real Vision models on the Mac that hosts the tests.
final class VisionTests: XCTestCase {
    private func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        body(c)
        return c.makeImage()!
    }

    private func scene(_ seed: UInt64, size: Int = 600, shift: CGFloat = 0) -> CGImage {
        var s = seed &* 0x9E3779B97F4A7C15 | 1
        func u() -> CGFloat { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return CGFloat(s % 10_000) / 10_000 }
        return draw(size, size * 3 / 4) { c in
            let k = CGFloat(size)
            c.setFillColor(CGColor(red: u(), green: u(), blue: u(), alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: k, height: k))
            for _ in 0..<14 {
                c.setFillColor(CGColor(red: u(), green: u(), blue: u(), alpha: 1))
                let r = CGRect(x: (u() + shift) * k, y: u() * k * 0.75, width: (0.05 + u() * 0.3) * k, height: (0.05 + u() * 0.3) * k)
                if u() > 0.5 { c.fillEllipse(in: r) } else { c.fill(r) }
            }
        }
    }

    private func text(_ lines: [String]) -> CGImage {
        draw(700, 900) { c in
            for (i, line) in lines.enumerated() {
                let a = NSAttributedString(string: line, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 40, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
                ])
                c.textPosition = CGPoint(x: 50, y: 820 - CGFloat(i) * 70)
                CTLineDraw(CTLineCreateWithAttributedString(a), c)
            }
        }
    }

    func testEveryCategoryLabelExistsInVisionsTaxonomy() throws {
        let known = Set(try VNClassifyImageRequest().supportedIdentifiers())
        XCTAssertGreaterThan(known.count, 500)
        XCTAssertEqual(CategoryRules.allLabels.subtracting(known).sorted(), [], "labels Vision does not know")
    }

    func testFeaturePrintProbePassesWhereTheModelWorks() { XCTAssertTrue(VisionAnalyzer.hasWorkingFeaturePrints) }

    func testFeaturePrintDistanceSeparatesScenes() throws {
        let a = try XCTUnwrap(VisionAnalyzer.featurePrint(scene(1)))
        XCTAssertEqual(a.values.count, 768)
        let same = try XCTUnwrap(VisionAnalyzer.featurePrint(scene(1, size: 400)))
        let shifted = try XCTUnwrap(VisionAnalyzer.featurePrint(scene(1, shift: 0.03)))
        let others = try (2...8).map { try XCTUnwrap(VisionAnalyzer.featurePrint(scene($0))) }
        let nearestOther = others.map { a.distance(to: $0) }.min()!
        print("CALIBRATION synthetic: resized=\(a.distance(to: same)) shifted=\(a.distance(to: shifted)) nearestOther=\(nearestOther)")
        XCTAssertLessThan(a.distance(to: same), 0.8, "a small copy must stay below the near-duplicate veto")
        XCTAssertLessThan(a.distance(to: shifted), nearestOther)
    }

    func testOurDistanceAgreesWithVisions() throws {
        func observation(_ i: CGImage) throws -> VNFeaturePrintObservation {
            let r = VNGenerateImageFeaturePrintRequest(); r.revision = VNGenerateImageFeaturePrintRequestRevision2; r.imageCropAndScaleOption = .scaleFill
            try VNImageRequestHandler(cgImage: i).perform([r]); return r.results!.first!
        }
        for s in UInt64(2)...6 {
            var d: Float = 0
            try observation(scene(1)).computeDistance(&d, to: observation(scene(s)))
            let ours = try VisionAnalyzer.featurePrint(scene(1))!.distance(to: VisionAnalyzer.featurePrint(scene(s))!)
            print("CALIBRATION vision=\(d) ours=\(ours)")
            XCTAssertEqual(ours, d, accuracy: 0.05)
        }
    }

    /// Uses the photographs that ship with macOS: a reframed copy should fall under the default threshold, others well above.
    func testDefaultThresholdSuitsRealPhotographs() throws {
        let root = "/System/Library/Desktop Pictures"
        var images: [CGImage] = []
        for case let f as String in FileManager.default.enumerator(atPath: root) ?? .init() where images.count < 12 && ["heic", "jpg", "png"].contains((f as NSString).pathExtension.lowercased()) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary
            if let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: root + "/" + f) as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, options) { images.append(i) }
        }
        try XCTSkipIf(images.count < 3, "no system photos here")
        let whole = try images.compactMap(VisionAnalyzer.featurePrint)
        let cropped = try images.compactMap { i in try VisionAnalyzer.featurePrint(i.cropping(to: CGRect(x: i.width / 12, y: i.height / 12, width: i.width * 5 / 6, height: i.height * 5 / 6))!) }
        let reframed = zip(whole, cropped).map { $0.distance(to: $1) }.sorted()
        var different: [Float] = []
        for i in whole.indices { for j in 0..<i { different.append(whole[i].distance(to: whole[j])) } }
        different.sort()
        print("CALIBRATION photos n=\(images.count) reframed=\(reframed) different min=\(different.first!) median=\(different[different.count / 2])")
        XCTAssertGreaterThan(different[different.count / 2], 2 * reframed[reframed.count / 2])
        XCTAssertLessThan(reframed[reframed.count / 2], GroupingSettings.balanced.similarDistance)
    }

    func testTextRecognitionFindsAReceipt() throws {
        let image = text(["GREEN MARKET", "Rice 5kg 1250.00", "Tea 340.50", "SUBTOTAL 1590.50", "TOTAL 1590.50", "CASH 2000.00"])
        let t = try VisionAnalyzer.text(image)
        XCTAssertGreaterThanOrEqual(t.amounts, 3)
        XCTAssertGreaterThanOrEqual(t.receiptTerms, 2)
        let asset = PhotoAssetRecord(id: "r", kind: .image, creationDate: nil, pixelWidth: 700, pixelHeight: 900)
        let labels = try VisionAnalyzer.labels(image)
        let record = try VisionAnalyzer.analyze(image, asset: asset, isFullPreview: true, classify: true)
        print("CALIBRATION receipt labels=\(labels.sorted { $0.value > $1.value }.prefix(6)) category=\(String(describing: record.category))")
        XCTAssertTrue([.receipt, .document].contains(record.category))
    }

    func testFullAnalysisOfOneImage() throws {
        let asset = PhotoAssetRecord(id: "x", kind: .image, creationDate: nil, pixelWidth: 4032, pixelHeight: 3024)
        let r = try VisionAnalyzer.analyze(scene(3), asset: asset, isFullPreview: true, classify: true)
        XCTAssertNotNil(r.featurePrint)
        XCTAssertNotNil(r.quality?.sharpness)
        XCTAssertNotNil(r.category)
        XCTAssertTrue(r.hashIsReliable)
        XCTAssertNil(try VisionAnalyzer.analyze(scene(3), asset: asset, isFullPreview: false, classify: false).quality?.sharpness)
    }

    /// Many analyses started at once, with the model probe racing them, must all finish.
    func testManyConcurrentAnalysesDoNotStall() async throws {
        let image = scene(9), asset = PhotoAssetRecord(id: "x", kind: .image, creationDate: nil, pixelWidth: 4032, pixelHeight: 3024)
        let done = try await withThrowingTaskGroup(of: Int.self) { group in
            for i in 0..<16 {
                group.addTask {
                    if i % 4 == 0 { _ = try await BlockingWork.run { VisionAnalyzer.hasWorkingFeaturePrints } }
                    _ = try await BlockingWork.run { try VisionAnalyzer.analyze(image, asset: asset, isFullPreview: true, classify: true) }
                    return 1
                }
            }
            return try await group.reduce(0, +)
        }
        XCTAssertEqual(done, 16)
    }

    func testVisionThroughput() throws {
        let image = scene(5), asset = PhotoAssetRecord(id: "x", kind: .image, creationDate: nil, pixelWidth: 4032, pixelHeight: 3024)
        let t = Date()
        for _ in 0..<30 { _ = try VisionAnalyzer.analyze(image, asset: asset, isFullPreview: true, classify: true) }
        print(String(format: "BENCH vision %.1f ms per image, one at a time, on this Mac", Date().timeIntervalSince(t) / 30 * 1000))
    }

    func testLumaOrientationAndSize() throws {
        let i = draw(1000, 500) { c in c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 250, width: 1000, height: 250)) }
        let l = try XCTUnwrap(LumaImage(i, maxEdge: 200))
        XCTAssertEqual([l.width, l.height], [200, 100])
        XCTAssertLessThan(l.pixels[5 * 200 + 100], 10, "top row is the top of the picture")
        XCTAssertGreaterThan(l.pixels[95 * 200 + 100], 245)
    }
}
#endif
