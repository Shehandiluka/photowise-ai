#if canImport(Vision)
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import XCTest
@testable import PhotoWiseCore
@testable import PhotoWiseMedia

/// Runs the app's own analysis over the evaluation pictures and writes down only fingerprints and labels.
/// `EvaluationTests` turns those into accuracy figures. Needs PHOTOWISE_DATASET and PHOTOWISE_DUMP.
final class EvaluationDump: XCTestCase {
    private struct Job: Sendable { let set: String, name: String, group: String, variant: String, url: URL }

    func testDump() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["PHOTOWISE_DATASET"], let target = env["PHOTOWISE_DUMP"] else { throw XCTSkip("evaluation only") }
        var jobs: [Job] = []
        for set in ["unrelated", "sequence", "screens"] {
            let folder = URL(fileURLWithPath: root).appendingPathComponent(set)
            for (i, f) in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().enumerated() {
                let name = (f as NSString).deletingPathExtension, url = folder.appendingPathComponent(f)
                jobs.append(Job(set: set, name: name, group: name, variant: "original", url: url))
                if set == "unrelated", i < 200 { for v in Self.variants { jobs.append(Job(set: set, name: name, group: name, variant: v, url: url)) } }
            }
        }
        let lines = try await Self.map(jobs) { job -> String? in
            guard let original = Self.load(job.url, edge: 2048), let image = Self.variant(job.variant, of: original) else { return nil }
            // What Photos would hand the app: a 512-pixel preview.
            guard let preview = Self.scaled(image, edge: 512), let luma = LumaImage(preview) else { return nil }
            let print = try? VisionAnalyzer.featurePrint(preview)
            return [job.set, job.group, job.variant, "\(image.width)", "\(image.height)", String(PerceptualHash.dct(luma), radix: 16), String(PerceptualHash.difference(luma), radix: 16),
                    PerceptualHash.isInformative(luma) ? "1" : "0", print?.data.base64EncodedString() ?? "", Thumbprint(luma)?.data.base64EncodedString() ?? ""].joined(separator: "\t")
        }
        try lines.joined(separator: "\n").write(toFile: target + "/pairs.tsv", atomically: true, encoding: .utf8)

        let folder = URL(fileURLWithPath: root).appendingPathComponent("category")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        let rows = try await Self.map(files) { f -> String? in
            guard let image = Self.load(folder.appendingPathComponent(f), edge: 512), let labels = try? VisionAnalyzer.labels(image) else { return nil }
            let faces = (try? VisionAnalyzer.faces(image).count) ?? 0
            // Always read the text here, so any rule about when to read it can be tried afterwards.
            let text = (try? VisionAnalyzer.text(image)) ?? .init(words: 0, amounts: 0, receiptTerms: 0)
            let isPaper = CategoryRules.receiptLabels.union(CategoryRules.documentLabels).contains { (labels[$0] ?? 0) >= 0.1 } || f.contains("receipt") || f.contains("document")
            let sharp = isPaper ? (Self.load(folder.appendingPathComponent(f), edge: 1536).flatMap { try? Self.numbers($0) } ?? "") : ""
            let top = labels.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(40).map { "\($0.key):\(String(format: "%.3f", $0.value))" }.joined(separator: ",")
            return [f, "\(faces)", "\(text.words)", "\(text.amounts)", "\(text.receiptTerms)", top, sharp, "\(image.width)x\(image.height)"].joined(separator: "\t")
        }
        try rows.joined(separator: "\n").write(toFile: target + "/categories.tsv", atomically: true, encoding: .utf8)
        try VNClassifyImageRequest().supportedIdentifiers().joined(separator: "\n").write(toFile: target + "/taxonomy.txt", atomically: true, encoding: .utf8)
        print("EVAL dumped \(lines.count) of \(jobs.count) pictures, \(rows.count) of \(files.count) category pictures")
        XCTAssertGreaterThan(lines.count, jobs.count * 9 / 10)
    }

    private static func map<T: Sendable>(_ items: [T], _ body: @escaping @Sendable (T) throws -> String?) async throws -> [String] {
        try await withThrowingTaskGroup(of: (Int, String?).self) { group in
            var next = 0, out = [String?](repeating: nil, count: items.count)
            func add() {
                guard next < items.count else { return }
                let i = next, item = items[i]
                next += 1
                group.addTask { (i, try await BlockingWork.run { try body(item) }) }
            }
            for _ in 0..<4 { add() }
            while let (i, line) = try await group.next() { out[i] = line; add() }
            return out.compactMap { $0 }
        }
    }

    /// Counts that might tell a receipt from a letter, read at the slower, more accurate level. The text itself is not kept.
    private static func numbers(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let boxes = (request.results ?? []).compactMap { r in r.topCandidates(1).first.map { ($0.string, r.boundingBox) } }
        let summary = CategoryRules.TextSummary(lines: boxes.map(\.0))
        let withDigits = boxes.filter { $0.0.contains(where: \.isNumber) }.count
        let short = boxes.filter { $0.0.split(separator: " ").count <= 4 }.count
        let loose = boxes.flatMap { $0.0.split(separator: " ") }.filter { w in w.range(of: #"^[^0-9]{0,4}[0-9]{1,3}([., ]?[0-9]{3})*[.,][0-9]{2}[^0-9]{0,4}$"#, options: .regularExpression) != nil }.count
        return "\(boxes.count),\(summary.words),\(summary.amounts),\(summary.receiptTerms),\(withDigits),\(short),\(loose)"
    }

    static let variants = ["resize50", "resize25", "jpeg50", "jpeg20", "chat", "bright", "mono", "warm", "crop5", "crop10", "crop25", "caption", "mirror"]

    private static func load(_ url: URL, edge: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }

    private static func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: max(1, w), height: max(1, h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        body(c)
        return c.makeImage()
    }

    private static func scaled(_ i: CGImage, edge: Int) -> CGImage? {
        let k = min(1, Double(edge) / Double(max(i.width, i.height))), w = Int(Double(i.width) * k), h = Int(Double(i.height) * k)
        return draw(w, h) { $0.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)) }
    }

    private static func jpeg(_ i: CGImage, _ quality: Double) -> CGImage? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(d), let s = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }

    private static let context = CIContext()
    private static func filter(_ i: CGImage, _ name: String, _ values: [String: Any]) -> CGImage? {
        let input = CIImage(cgImage: i)
        guard let f = CIFilter(name: name) else { return nil }
        f.setValue(input, forKey: kCIInputImageKey)
        for (k, v) in values { f.setValue(v, forKey: k) }
        return f.outputImage.flatMap { context.createCGImage($0, from: input.extent) }
    }

    private static func crop(_ i: CGImage, _ share: Double) -> CGImage? {
        let w = Double(i.width), h = Double(i.height)
        return i.cropping(to: CGRect(x: w * share / 2, y: h * share / 2, width: w * (1 - share), height: h * (1 - share)).integral)
    }

    private static func variant(_ v: String, of i: CGImage) -> CGImage? {
        let w = i.width, h = i.height
        switch v {
        case "original": return i
        case "resize50": return scaled(i, edge: max(w, h) / 2)
        case "resize25": return scaled(i, edge: max(w, h) / 4)
        case "jpeg50": return jpeg(i, 0.5)
        case "jpeg20": return jpeg(i, 0.2)
        case "chat": return scaled(i, edge: 1280).flatMap { jpeg($0, 0.45) }
        case "bright": return filter(i, "CIExposureAdjust", ["inputEV": 0.5])
        case "mono": return filter(i, "CIPhotoEffectMono", [:])
        case "warm": return filter(i, "CIPhotoEffectChrome", [:])
        case "crop5": return crop(i, 0.05)
        case "crop10": return crop(i, 0.10)
        case "crop25": return crop(i, 0.25)
        case "caption": return draw(w, h) { c in
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h / 7))
        }
        case "mirror": return draw(w, h) { c in c.translateBy(x: CGFloat(w), y: 0); c.scaleBy(x: -1, y: 1); c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        default: return nil
        }
    }
}
#endif
