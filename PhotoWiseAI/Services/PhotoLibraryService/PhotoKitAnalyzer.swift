import Foundation
import Photos
import PhotoWiseCore
import PhotoWiseMedia
import UIKit

/// Fetches a small preview, never the original, and hands it to the on-device analysis.
struct PhotoKitAnalyzer: AssetAnalyzer {
    /// Set only by Device check.
    var timings: StageTimings?

    private static let previewEdge: CGFloat = 512

    func analyze(_ record: PhotoAssetRecord, classify: Bool) async throws -> (record: ImageAnalysisRecord, isCloudOnly: Bool?) {
        guard let asset = PhotoKitLibrary.fetch([record.id])[record.id] else { throw AnalysisFailure(.missing) }
        var cloudOnly: Bool?
        let started = ContinuousClock.now
        var preview = try await PreviewRequest.image(for: asset, edge: Self.previewEdge, mode: .highQualityFormat)
        if preview.image == nil, preview.isInCloud {
            // The original is in iCloud. A small local preview may still exist, good enough for matching but not for sharpness.
            cloudOnly = true
            preview = try await PreviewRequest.image(for: asset, edge: 256, mode: .fastFormat)
        }
        guard let image = preview.image else { throw AnalysisFailure(preview.isInCloud || cloudOnly == true ? .cloudOnly : .undecodable) }
        let loaded = ContinuousClock.now
        defer { timings?.add(preview: loaded - started, analysis: ContinuousClock.now - loaded) }
        let wanted = min(Self.previewEdge, CGFloat(max(record.pixelWidth, record.pixelHeight)))
        let result = try await BlockingWork.run {
            guard let upright = image.uprightCGImage else { throw AnalysisFailure(.undecodable) }
            let isFull = CGFloat(max(upright.width, upright.height)) >= wanted * 0.9
            return try VisionAnalyzer.analyze(upright, asset: record, isFullPreview: isFull, classify: classify)
        }
        return (result, cloudOnly)
    }

    func producesFeaturePrints() async -> Bool { (try? await BlockingWork.run { VisionAnalyzer.hasWorkingFeaturePrints }) ?? false }

    func contentHash(of record: PhotoAssetRecord) async throws -> String? {
        guard let asset = PhotoKitLibrary.fetch([record.id])[record.id] else { return nil }
        // Every resource counts: a Live Photo with its video is not identical to the still alone.
        let resources = PHAssetResource.assetResources(for: asset).sorted { ($0.type.rawValue, $0.uniformTypeIdentifier) < ($1.type.rawValue, $1.uniformTypeIdentifier) }
        guard !resources.isEmpty else { return nil }
        let digest = DigestBox()
        for resource in resources {
            try Task.checkCancellation()
            digest.update(Data("\(resource.type.rawValue)|".utf8))
            guard try await Self.read(resource, into: digest) else { return nil }
        }
        return digest.finalize()
    }

    /// Streams one file. Stopping the scan stops the read, so a 4 GB video cannot hold it up.
    private static func read(_ resource: PHAssetResource, into digest: DigestBox) async throws -> Bool {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let request = RequestBox()
        let ok = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let id = PHAssetResourceManager.default().requestData(for: resource, options: options) { digest.update($0) } completionHandler: { continuation.resume(returning: $0 == nil) }
                request.started(id)
            }
        } onCancel: { request.cancel() }
        try Task.checkCancellation()
        return ok
    }
}

private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHAssetResourceDataRequestID?
    private var isCancelled = false
    func started(_ id: PHAssetResourceDataRequestID) {
        let stop = lock.withLock { self.id = id; return isCancelled }
        if stop { PHAssetResourceManager.default().cancelDataRequest(id) }
    }
    func cancel() {
        let id = lock.withLock { isCancelled = true; return self.id }
        if let id { PHAssetResourceManager.default().cancelDataRequest(id) }
    }
}

private final class DigestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var digest = ContentDigest()
    func update(_ data: Data) { lock.withLock { digest.update(data) } }
    func finalize() -> String { lock.withLock { digest.finalize() } }
}

/// One cancellable preview request with a time limit. Never uses the network.
enum PreviewRequest {
    struct Response: @unchecked Sendable {
        var image: UIImage?
        var isInCloud: Bool
    }

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Response, Error>?
        private var request: PHImageRequestID?
        private var finished = false

        func begin(_ c: CheckedContinuation<Response, Error>) -> Bool {
            lock.withLock {
                if finished { return false }
                continuation = c
                return true
            }
        }
        func started(_ id: PHImageRequestID) {
            let cancelNow = lock.withLock { request = id; return finished }
            if cancelNow { PHImageManager.default().cancelImageRequest(id) }
        }
        func finish(_ result: Result<Response, Error>, cancelRequest: Bool = false) {
            let (c, id) = lock.withLock { () -> (CheckedContinuation<Response, Error>?, PHImageRequestID?) in
                finished = true
                defer { continuation = nil }
                return (continuation, cancelRequest ? request : nil)
            }
            if let id { PHImageManager.default().cancelImageRequest(id) }
            c?.resume(with: result)
        }
    }

    static func image(for asset: PHAsset, edge: CGFloat, mode: PHImageRequestOptionsDeliveryMode, timeout: TimeInterval = 20) async throws -> Response {
        let options = PHImageRequestOptions()
        options.deliveryMode = mode
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = false
        options.version = .current
        let state = State()
        let timer = Task {
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            state.finish(.failure(AnalysisFailure(.timedOut)), cancelRequest: true)
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                guard state.begin(c) else { return c.resume(throwing: CancellationError()) }
                let id = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: edge, height: edge), contentMode: .aspectFit, options: options) { image, info in
                    let cloud = (info?[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue ?? false
                    state.finish(.success(Response(image: image, isInCloud: cloud)))
                }
                state.started(id)
            }
        } onCancel: {
            state.finish(.failure(CancellationError()), cancelRequest: true)
        }
    }
}

extension UIImage {
    /// The pixels the way the user sees them, with any EXIF rotation applied.
    var uprightCGImage: CGImage? {
        if imageOrientation == .up, let cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }
}
