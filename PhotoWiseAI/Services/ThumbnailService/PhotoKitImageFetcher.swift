import Photos
import PhotoWiseCore
import UIKit

/// Turns one `ImageRequest` into one PhotoKit request, and PhotoKit's callbacks into plain facts.
/// Judging whether a picture is good enough is left to `ImagePipeline`.
struct PhotoKitImageFetcher: ImageFetcher {
    typealias Image = UIImage
    let downloads: DownloadTracker

    func fetch(_ request: ImageRequest, allowNetwork: Bool, progress: @escaping @Sendable (Double) -> Void,
               deliver: @escaping @Sendable (ImageDelivery<UIImage>) -> Void) -> @Sendable () -> Void {
        guard let asset = PhotoKitLibrary.fetch([request.assetID])[request.assetID] else {
            deliver(ImageDelivery(image: nil, size: PixelSize(0, 0), isDegraded: false, problem: .missing))
            return {}
        }
        let options = Self.options(for: request.level, allowNetwork: allowNetwork)
        let downloads = self.downloads, token = UUID()
        options.progressHandler = { value, _, _, _ in
            downloads.update(token, value)
            progress(value)
        }
        let id = PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: request.target.width, height: request.target.height), contentMode: .aspectFit, options: options
        ) { image, info in
            let delivery = Self.delivery(image, info ?? [:], allowNetwork: allowNetwork)
            if !delivery.isDegraded { downloads.finish(token) }
            deliver(delivery)
        }
        return {
            PHImageManager.default().cancelImageRequest(id)
            downloads.finish(token)
        }
    }

    static func options(for level: ImageLevel, allowNetwork: Bool) -> PHImageRequestOptions {
        let o = PHImageRequestOptions()
        o.version = .current
        o.isNetworkAccessAllowed = allowNetwork
        // Opportunistic gives something to look at first; the pipeline never mistakes that for the result.
        o.deliveryMode = .opportunistic
        // `.fast` may return an odd size, which is fine for a cell and not for judging sharpness.
        o.resizeMode = level == .grid ? .fast : .exact
        return o
    }

    static func delivery(_ image: UIImage?, _ info: [AnyHashable: Any], allowNetwork: Bool) -> ImageDelivery<UIImage> {
        func flag(_ key: String) -> Bool { (info[key] as? NSNumber)?.boolValue ?? false }
        let inCloud = flag(PHImageResultIsInCloudKey)
        var problem: ImageProblem?
        if let error = info[PHImageErrorKey] as? NSError {
            let codes = [PHPhotosError.Code.networkAccessRequired.rawValue]
            if error.domain == PHPhotosErrorDomain, codes.contains(error.code) { problem = .needsDownload }
            else if error.domain == NSURLErrorDomain || !NetworkPolicy.shared.isOnline { problem = .offline }
            else { problem = inCloud ? .needsDownload : .failed }
        } else if inCloud {
            problem = allowNetwork && !NetworkPolicy.shared.isOnline ? .offline : .needsDownload
        }
        // Size as displayed: UIImage swaps width and height for rotated photos.
        let size = image.map { PixelSize(Int(($0.size.width * $0.scale).rounded()), Int(($0.size.height * $0.scale).rounded())) } ?? PixelSize(0, 0)
        return ImageDelivery(image: image, size: size, isDegraded: flag(PHImageResultIsDegradedKey), isInCloud: inCloud, problem: problem)
    }
}

/// What is coming down from iCloud right now, for the status line in Library and Storage.
final class DownloadTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [UUID: Double] = [:]
    func update(_ id: UUID, _ value: Double) { lock.withLock { active[id] = value < 1 ? value : nil } }
    func finish(_ id: UUID) { lock.withLock { active[id] = nil } }
    var count: Int { lock.withLock { active.count } }
}
