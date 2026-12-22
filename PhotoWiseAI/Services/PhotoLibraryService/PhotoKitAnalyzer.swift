import Foundation
import Photos
import PhotoWiseCore
import PhotoWiseMedia
import UIKit

/// Fetches a small preview, not the original, and hands it to the on-device analysis.
/// When the preview itself is in iCloud, Photos may fetch it if the user's setting and the connection allow.
struct PhotoKitAnalyzer: AssetAnalyzer {
    /// Set only by Device check.
    var timings: StageTimings?

    private static let previewEdge: CGFloat = 512

    func analyze(_ record: PhotoAssetRecord, classify: Bool) async throws -> (record: ImageAnalysisRecord, isCloudOnly: Bool?) {
        guard let asset = PhotoKitLibrary.fetch([record.id])[record.id] else { throw AnalysisFailure(.missing) }
        let started = ContinuousClock.now
        let wanted = min(Self.previewEdge, CGFloat(max(record.pixelWidth, record.pixelHeight)))
        func isFull(_ image: UIImage?) -> Bool { image.map { max($0.size.width, $0.size.height) * $0.scale >= wanted * 0.9 } ?? false }

        var preview = try await PreviewRequest.image(for: asset, edge: Self.previewEdge, mode: .highQualityFormat)
        if !isFull(preview.image), NetworkPolicy.shared.allowsScan {
            let remote = try? await PreviewRequest.image(for: asset, edge: Self.previewEdge, mode: .highQualityFormat, allowNetwork: true, timeout: 45)
            try Task.checkCancellation()
            if let remote, remote.image != nil { preview = remote }
        }
        if preview.image == nil {
            // A tiny local copy still tells screenshots from sunsets. Its size is recorded, and it never proves a duplicate.
            let tiny = try await PreviewRequest.image(for: asset, edge: 256, mode: .fastFormat)
            preview.image = tiny.image
            preview.isInCloud = preview.isInCloud || tiny.isInCloud
        }
        guard let image = preview.image else { throw AnalysisFailure(preview.isInCloud ? .cloudOnly : .undecodable) }
        let loaded = ContinuousClock.now
        defer { timings?.add(preview: loaded - started, analysis: ContinuousClock.now - loaded) }
        let full = isFull(image)
        let result = try await BlockingWork.run {
            guard let upright = image.uprightCGImage else { throw AnalysisFailure(.undecodable) }
            return try VisionAnalyzer.analyze(upright, asset: record, isFullPreview: full, classify: classify)
        }
        let isLocal = await OriginalFile.isOnDevice(asset)
        return (result, isLocal.map { !$0 })
    }

    func videoSignature(of record: PhotoAssetRecord) async throws -> VideoSignature? {
        guard let frames = try await VideoFrames.images(id: record.id, edge: 256, allowNetwork: false) else { return nil }
        return try await BlockingWork.run { VideoSignature(images: frames.map { $0.flatMap { LumaImage($0) } }) }
    }

    func canFetchPreviews() async -> Bool { NetworkPolicy.shared.allowsScan }

    func producesFeaturePrints() async -> Bool { (try? await BlockingWork.run { VisionAnalyzer.hasWorkingFeaturePrints }) ?? false }

    func contentHash(of record: PhotoAssetRecord) async throws -> String? {
        try await OriginalFile.digest(of: record.id, allowNetwork: false)
    }
}

/// Facts about an asset's original files, read through PhotoKit's public resource API.
enum OriginalFile {
    /// Whether the main original can be read without the network. PhotoKit has no property for this, so the first
    /// bytes are requested with the network off and the read is stopped at once. Nil when there is no clear answer.
    static func isOnDevice(_ asset: PHAsset) async -> Bool? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let main = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let once = Once(), request = RequestBox()
        return await withCheckedContinuation { (c: CheckedContinuation<Bool?, Never>) in
            let id = PHAssetResourceManager.default().requestData(for: main, options: options) { _ in
                if once.claim() { c.resume(returning: true); request.cancel() }
            } completionHandler: { error in
                guard once.claim() else { return }
                guard let error = error as NSError? else { return c.resume(returning: true) }
                let needsNetwork = error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.Code.networkAccessRequired.rawValue
                c.resume(returning: needsNetwork ? false : nil)
            }
            request.started(id)
        }
    }

    /// SHA-256 over every original resource, or nil if they cannot all be read.
    static func digest(of id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)? = nil) async throws -> String? {
        guard let asset = PhotoKitLibrary.fetch([id])[id] else { return nil }
        // Every resource counts: a Live Photo with its video is not identical to the still alone.
        let resources = PHAssetResource.assetResources(for: asset).sorted { ($0.type.rawValue, $0.uniformTypeIdentifier) < ($1.type.rawValue, $1.uniformTypeIdentifier) }
        guard !resources.isEmpty else { return nil }
        let digest = DigestBox()
        for (n, resource) in resources.enumerated() {
            try Task.checkCancellation()
            digest.update(Data("\(resource.type.rawValue)|".utf8))
            let count = Double(resources.count)
            guard try await read(resource, into: digest, allowNetwork: allowNetwork, progress: { progress?((Double(n) + $0) / count) }) else { return nil }
        }
        return digest.finalize()
    }

    /// Streams one file. Stopping the scan stops the read, so a 4 GB video cannot hold it up.
    private static func read(_ resource: PHAssetResource, into digest: DigestBox, allowNetwork: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.progressHandler = progress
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

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func claim() -> Bool { lock.withLock { defer { used = true }; return !used } }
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

/// One cancellable preview request with a time limit.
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

    static func image(for asset: PHAsset, edge: CGFloat, mode: PHImageRequestOptionsDeliveryMode, allowNetwork: Bool = false, timeout: TimeInterval = 20) async throws -> Response {
        let options = PHImageRequestOptions()
        options.deliveryMode = mode
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = allowNetwork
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
