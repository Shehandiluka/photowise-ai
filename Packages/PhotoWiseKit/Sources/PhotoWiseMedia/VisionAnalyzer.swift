#if canImport(Vision)
import CoreGraphics
import Foundation
import PhotoWiseCore
import Vision

extension LumaImage {
    /// Draws an upright CGImage into an 8-bit grey buffer no larger than `maxEdge` on its long side.
    public init?(_ image: CGImage, maxEdge: Int = 512) {
        let scale = min(1, Double(maxEdge) / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * scale).rounded())), h = max(1, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            // Transparent PNGs are judged as they would look on white.
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        self.init(width: w, height: h, pixels: pixels)
    }
}

/// Vision's `perform` blocks its thread while waiting for work it has queued elsewhere. Blocking Swift's small shared
/// thread pool that way can stall the whole app, so all image analysis runs on this queue instead.
public enum BlockingWork {
    private static let queue = DispatchQueue(label: "com.swiftlabslk.photowiseai.analysis", qos: .utility, attributes: .concurrent)

    public static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try autoreleasepool { try body() } }) }
        }
    }
}

/// On-device Vision requests. Nothing here touches the network.
public enum VisionAnalyzer {
    /// 768 normalised values. Pinned, because distances from different revisions are not comparable.
    static let featurePrintRevision = VNGenerateImageFeaturePrintRequestRevision2

    public static func featurePrint(_ image: CGImage) throws -> FeatureVector? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = featurePrintRevision
        request.imageCropAndScaleOption = .scaleFill
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let print = request.results?.first, print.elementType == .float else { return nil }
        let floats = print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(print.elementCount)) }
        return FeatureVector(floats)
    }

    /// The number of faces, and the best capture quality among them.
    public static func faces(_ image: CGImage) throws -> (count: Int, quality: Double?) {
        let request = VNDetectFaceCaptureQualityRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let faces = request.results ?? []
        return (faces.count, faces.compactMap(\.faceCaptureQuality).max().map(Double.init))
    }

    public static func labels(_ image: CGImage) throws -> [String: Float] {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        // A working classifier is always at least slightly sure of something. If not, report failure, not "Other".
        guard let results = request.results, results.contains(where: { $0.confidence >= 0.02 }) else { throw AnalysisFailure(.undecodable) }
        return Dictionary(results.filter { $0.confidence >= 0.1 }.map { ($0.identifier, $0.confidence) }, uniquingKeysWith: max)
    }

    public static func text(_ image: CGImage, careful: Bool = false) throws -> CategoryRules.TextSummary {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = careful ? .accurate : .fast
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return CategoryRules.TextSummary(lines: (request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    /// Builds the full analysis for one preview. A Vision request that fails costs only its own result:
    /// hashes and quality do not depend on it.
    /// - Parameter isFullPreview: false when only a small preview was available, so sharpness cannot be judged.
    public static func analyze(_ image: CGImage, asset: PhotoAssetRecord, isFullPreview: Bool, classify: Bool) throws -> ImageAnalysisRecord {
        guard let luma = LumaImage(image) else { throw AnalysisFailure(.undecodable) }
        var record = ImageAnalysisRecord(
            assetIdentifier: asset.id, perceptualHash: PerceptualHash.dct(luma), differenceHash: PerceptualHash.difference(luma),
            hashIsReliable: PerceptualHash.isInformative(luma), previewEdge: max(image.width, image.height)
        )
        if asset.kind == .image { record.thumbprint = Thumbprint(luma) }
        if hasWorkingFeaturePrints { record.featurePrint = try? featurePrint(image) }
        guard asset.kind == .image else { return record }
        record.quality = QualityEngine.analyze(luma, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, canJudgeSharpness: isFullPreview)
        if asset.isScreenshot {
            record.category = classify ? .screenshot : nil
            return record
        }
        let faces = try? faces(image)
        record.faceQuality = faces?.quality
        if classify, let labels = try? labels(image) {
            let count = faces?.count ?? 0
            let text = CategoryRules.needsText(asset: asset, labels: labels, faceCount: count) ? try? text(image, careful: CategoryRules.needsCarefulText(labels)) : nil
            record.category = CategoryRules.classify(asset: asset, labels: labels, faceCount: count, text: text)
        }
        return record
    }

    /// Whether the feature-print model works here, checked before first use. Some simulators return the same vector for
    /// every image instead of failing, which would make unrelated photos look like perfect matches. So two very
    /// different pictures must also come out different.
    /// A "no" is not remembered, because iOS may refuse Vision only while the app is in the background.
    public static var hasWorkingFeaturePrints: Bool {
        probeLock.withLock {
            if !probePassed { probePassed = runProbe() }
            return probePassed
        }
    }

    private static let probeLock = NSLock()
    nonisolated(unsafe) private static var probePassed = false

    private static func runProbe() -> Bool {
        guard let a = probe({ x, y in UInt8((x * 7 + y * 3) % 256) }), let b = probe({ x, y in (x / 24 + y / 24) % 2 == 0 ? 20 : 235 }),
              let first = try? featurePrint(a), let second = try? featurePrint(b) else { return false }
        return first.distance(to: second) > 0.1
    }

    private static func probe(_ value: (Int, Int) -> UInt8) -> CGImage? {
        let n = 240
        var pixels = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { pixels[y * n + x] = value(x, y) } }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
#endif
