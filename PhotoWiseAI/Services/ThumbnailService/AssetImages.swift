import AVFoundation
import Photos
import SwiftUI
import UIKit

/// Loads images for display. Grid thumbnails stay on the device; only a photo the user opens may come from iCloud.
@MainActor
final class AssetImages {
    static let shared = AssetImages()
    private let manager = PHCachingImageManager()
    private let assets = NSCache<NSString, PHAsset>()

    private init() { assets.countLimit = 4000 }

    func asset(_ id: String) -> PHAsset? {
        if let a = assets.object(forKey: id as NSString) { return a }
        guard let a = PhotoKitLibrary.fetch([id])[id] else { return nil }
        assets.setObject(a, forKey: id as NSString)
        return a
    }

    func forget(_ ids: [String]) { ids.forEach { assets.removeObject(forKey: $0 as NSString) } }

    enum Update: @unchecked Sendable {
        case image(UIImage, isFinal: Bool)
        case downloading(Double)
        case unavailable
    }

    /// Delivers a quick preview first, then the sharp version.
    func images(for id: String, pixels: CGFloat, fill: Bool, allowNetwork: Bool) -> AsyncStream<Update> {
        AsyncStream { continuation in
            guard let asset = asset(id) else {
                continuation.yield(.unavailable)
                continuation.finish()
                return
            }
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = allowNetwork
            options.progressHandler = { progress, _, _, _ in continuation.yield(.downloading(progress)) }
            let manager = self.manager
            let request = manager.requestImage(for: asset, targetSize: CGSize(width: pixels, height: pixels), contentMode: fill ? .aspectFill : .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                if let image { continuation.yield(.image(image, isFinal: !degraded)) } else if !degraded { continuation.yield(.unavailable) }
                if !degraded { continuation.finish() }
            }
            continuation.onTermination = { if case .cancelled = $0 { manager.cancelImageRequest(request) } }
        }
    }

    /// Only for videos the user opens to watch.
    func playerItem(for id: String) async -> AVPlayerItem? {
        guard let asset = asset(id) else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        return await withCheckedContinuation { c in
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in c.resume(returning: item) }
        }
    }

    /// Evenly spaced frames, if the video file is already on this device. Never downloads.
    func frames(for id: String, count: Int) async -> [UIImage] {
        guard let asset = asset(id) else { return [] }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        let video: AVAsset? = await withCheckedContinuation { c in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { v, _, _ in c.resume(returning: v) }
        }
        guard let video else { return [] }
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        var out: [UIImage] = []
        for i in 0..<count {
            let time = CMTime(seconds: asset.duration * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            if let frame = try? await generator.image(at: time).image { out.append(UIImage(cgImage: frame)) }
        }
        return out
    }
}
