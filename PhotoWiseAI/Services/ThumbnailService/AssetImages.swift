import AVFoundation
import Photos
import PhotoWiseCore
import SwiftUI
import UIKit

/// The app's one way to get pictures, frames and players for showing on screen.
@MainActor
final class AssetImages {
    static let shared = AssetImages()
    let downloads = DownloadTracker()
    let pipeline: ImagePipeline<UIImage>
    private let frameCache = NSCache<NSString, FrameSet>()
    private var warning: NSObjectProtocol?

    final class FrameSet { let images: [UIImage]; init(_ i: [UIImage]) { images = i } }

    private init() {
        pipeline = ImagePipeline(fetcher: PhotoKitImageFetcher(downloads: downloads))
        frameCache.totalCostLimit = 40 << 20
        warning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseMemory() }
        }
    }

    func releaseMemory() {
        pipeline.removeAll()
        frameCache.removeAllObjects()
    }

    func forget(_ ids: [String]) { pipeline.forget(Set(ids)) }

    // MARK: Video

    /// Streams or downloads as needed. Only for a video the user has opened.
    func playerItem(for id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> AVPlayerItem {
        guard let asset = PhotoKitLibrary.fetch([id])[id] else { throw PictureError.missing }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        options.progressHandler = { value, _, _, _ in progress(value) }
        let box = RequestID()
        let item: AVPlayerItem? = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                box.started(PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in c.resume(returning: item) })
            }
        } onCancel: { box.cancel() }
        try Task.checkCancellation()
        guard let item else { throw NetworkPolicy.shared.isOnline ? PictureError.failed : PictureError.offline }
        return item
    }

    /// Frames spread over the video, at `edge` pixels, cached per video version and size.
    /// - Returns: nil when the video is not on this device and downloading is not allowed.
    func frames(for asset: PhotoAssetRecord, edge: Int, allowNetwork: Bool) async -> [UIImage]? {
        let key = "\(asset.id)|\(asset.modificationDate?.timeIntervalSince1970 ?? 0)|\(edge)" as NSString
        if let hit = frameCache.object(forKey: key) { return hit.images }
        guard let frames = try? await VideoFrames.images(id: asset.id, edge: edge, allowNetwork: allowNetwork), !Task.isCancelled else { return nil }
        let images = frames.compactMap { $0.map { UIImage(cgImage: $0) } }
        guard !images.isEmpty else { return nil }
        frameCache.setObject(FrameSet(images), forKey: key, cost: images.reduce(0) { $0 + ($1.cgImage.map { $0.bytesPerRow * $0.height } ?? 0) })
        return images
    }
}

enum PictureError: Error { case missing, offline, failed }

/// Lets a task cancel a PhotoKit request whose identifier only arrives after it has started.
final class RequestID: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHImageRequestID?
    private var isCancelled = false
    func started(_ id: PHImageRequestID) {
        let stop = lock.withLock { self.id = id; return isCancelled }
        if stop { PHImageManager.default().cancelImageRequest(id) }
    }
    func cancel() {
        let id = lock.withLock { isCancelled = true; return self.id }
        if let id { PHImageManager.default().cancelImageRequest(id) }
    }
}

/// Reads frames with AVAssetImageGenerator: upright, in the video's own shape, no larger than asked.
enum VideoFrames {
    static func asset(id: String, allowNetwork: Bool) async throws -> AVAsset? {
        guard let video = PhotoKitLibrary.fetch([id])[id], video.mediaType == .video else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = allowNetwork ? .mediumQualityFormat : .automatic
        let box = RequestID()
        let result: AVAsset? = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                box.started(PHImageManager.default().requestAVAsset(forVideo: video, options: options) { a, _, _ in c.resume(returning: a) })
            }
        } onCancel: { box.cancel() }
        try Task.checkCancellation()
        return result
    }

    static func generator(_ asset: AVAsset, edge: Int) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: edge, height: edge)
        // Close to the asked time, so that two copies of a video give the same frames.
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        return g
    }

    static func images(id: String, edge: Int, allowNetwork: Bool) async throws -> [CGImage?]? {
        guard let asset = try await asset(id: id, allowNetwork: allowNetwork) else { return nil }
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0 else { return nil }
        let generator = generator(asset, edge: edge)
        var out: [CGImage?] = []
        try await withTaskCancellationHandler {
            for share in VideoSignature.positions {
                try Task.checkCancellation()
                out.append(try? await generator.image(at: CMTime(seconds: length * share, preferredTimescale: 600)).image)
            }
        } onCancel: { generator.cancelAllCGImageGeneration() }
        return out
    }
}
