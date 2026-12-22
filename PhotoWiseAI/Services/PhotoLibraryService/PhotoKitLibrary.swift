import Foundation
import Photos
import PhotoWiseCore
import UniformTypeIdentifiers

/// The Photos library, seen through PhotoWise's `AssetLibrary` protocol.
struct PhotoKitLibrary: AssetLibrary {
    static func currentAccess() -> LibraryAccess {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: return .full
        case .limited: return .limited
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    static func requestAccess() async -> LibraryAccess {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return currentAccess()
    }

    func access() async -> LibraryAccess { Self.currentAccess() }

    func enumerate(batchSize: Int, _ body: @Sendable ([PhotoAssetRecord]) async throws -> Void) async throws {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        // iOS returns hidden photos only when the user has allowed it. They are indexed so they can be protected.
        options.includeHiddenAssets = true
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        var start = 0
        while start < result.count {
            let batch = autoreleasepool { () -> [PhotoAssetRecord] in
                let range = start..<min(start + batchSize, result.count)
                return result.objects(at: IndexSet(integersIn: range)).map(Self.record)
            }
            try await body(batch)
            start += batchSize
        }
    }

    static func record(_ a: PHAsset) -> PhotoAssetRecord {
        var traits: AssetTraits = []
        if a.mediaSubtypes.contains(.photoScreenshot) { traits.insert(.screenshot) }
        if a.mediaSubtypes.contains(.photoLive) { traits.insert(.livePhoto) }
        if a.hasAdjustments { traits.insert(.edited) }
        if a.canPerform(.delete) { traits.insert(.deletable) }
        let kind: MediaKind = a.mediaType == .video ? .video : .image
        return PhotoAssetRecord(
            id: a.localIdentifier, kind: kind, creationDate: a.creationDate, modificationDate: a.modificationDate,
            pixelWidth: a.pixelWidth, pixelHeight: a.pixelHeight, duration: a.duration,
            fileSize: PhotoAssetRecord.estimatedFileSize(kind: kind, width: a.pixelWidth, height: a.pixelHeight, duration: a.duration),
            isFavorite: a.isFavorite, isHidden: a.isHidden, traits: traits, burstIdentifier: a.burstIdentifier
        )
    }

    static func fetch(_ ids: [String]) -> [String: PHAsset] {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = true
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options)
        var out: [String: PHAsset] = [:]
        result.enumerateObjects { a, _, _ in out[a.localIdentifier] = a }
        return out
    }

    func details(for assets: [PhotoAssetRecord]) async throws -> [PhotoAssetRecord] {
        autoreleasepool {
            let live = Self.fetch(assets.map(\.id))
            return assets.map { record in
                guard let asset = live[record.id] else { return record }
                var r = record
                let resources = PHAssetResource.assetResources(for: asset)
                let sizes = resources.map(Self.fileSize)
                let total = sizes.compactMap { $0 }.reduce(0, +)
                if !sizes.isEmpty, total > 0, sizes.allSatisfy({ $0 != nil }) {
                    r.fileSize = total
                    r.isFileSizeExact = true
                }
                if resources.contains(where: { UTType($0.uniformTypeIdentifier)?.conforms(to: .rawImage) ?? false }) { r.traits.insert(.raw) }
                if let name = (resources.first { $0.type == .photo || $0.type == .video } ?? resources.first)?.originalFilename {
                    if r.kind == .video, CaptureHeuristics.isScreenRecording(fileName: name) {
                        r.traits.insert(.screenRecording)
                    } else if !r.isScreenshot, CaptureHeuristics.looksSavedFromElsewhere(fileName: name, hasLocation: asset.location != nil, width: r.pixelWidth, height: r.pixelHeight, kind: r.kind) {
                        r.traits.insert(.savedFromElsewhere)
                    }
                }
                return r
            }
        }
    }

    /// PhotoKit has no documented size property. This key has been readable for many releases, but it is not a
    /// promise, so it is probed first and every caller copes with nil by showing an estimate instead.
    private static func fileSize(_ resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return nil }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value
    }

    func existing(_ ids: [String]) async -> [String: PhotoAssetRecord] {
        guard Self.currentAccess().canRead else { return [:] }
        return Self.fetch(ids).mapValues(Self.record)
    }

    func countInUserAlbums(_ ids: [String]) async -> Int {
        // One query per item, so very large selections are left uncounted rather than made slow.
        guard ids.count <= 500 else { return 0 }
        return Self.fetch(ids).values.filter { PHAssetCollection.fetchAssetCollectionsContaining($0, with: .album, options: nil).count > 0 }.count
    }

    func delete(_ ids: [String]) async throws {
        let assets = Array(Self.fetch(ids).values)
        guard !assets.isEmpty else { return }
        do {
            // iOS shows its own confirmation here. There is no way around it, and PhotoWise does not want one.
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
        } catch let error as PHPhotosError where error.code == .userCancelled {
            throw DeletionError.cancelledByUser
        }
    }
}

/// Tells the app when the library changes, whoever changed it.
final class LibraryObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onChange: @Sendable () -> Void
    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }
    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    func photoLibraryDidChange(_ changeInstance: PHChange) { onChange() }
}
