import Foundation
import Photos
import PhotoWiseCore
import UIKit

/// Lists come from the index, files straight from Photos. Originals kept in iCloud are downloaded by Photos on the way.
struct PhotoKitBackupSource: BackupSource {
    let index: PhotoIndex

    func totals() async throws -> [BackupShelf: (count: Int, bytes: Int64)] { try await index.backupTotals() }
    func items(_ shelf: BackupShelf) async throws -> [BackupItem] { try await index.backupItems(shelf) }
    func items(ids: [String]) async throws -> [BackupItem] { try await index.backupItems(ids: ids) }
    func markSent(_ ids: [String]) async throws { try await index.markSent(ids) }

    /// The original, its Live Photo video or RAW file, and the edited version. Photos' own edit recipes are left out.
    private static let wanted: Set<PHAssetResourceType> = [.photo, .video, .alternatePhoto, .pairedVideo, .fullSizePhoto, .fullSizeVideo]

    private static func resources(_ id: String) -> [PHAssetResource] {
        guard let asset = PhotoKitLibrary.fetch([id])[id] else { return [] }
        return PHAssetResource.assetResources(for: asset)
    }

    func files(of id: String) async throws -> [BackupFile] {
        let all = Self.resources(id), main = all.first { $0.type == .photo || $0.type == .video }
        let stem = ((main?.originalFilename ?? "") as NSString).deletingPathExtension
        return all.enumerated().filter { Self.wanted.contains($0.element.type) }.map { i, r in
            let isEdited = r.type == .fullSizePhoto || r.type == .fullSizeVideo
            // Photos calls every edited version "FullRender".
            return BackupFile(name: isEdited ? "\(stem)_edited.\((r.originalFilename as NSString).pathExtension)" : r.originalFilename, index: i, isEdited: isEdited)
        }
    }

    /// Tells one edit of a photo or video from the next. Nil when the recipe can't be read, so nothing is taken for backed up by mistake.
    func editID(of id: String) async -> String? {
        let all = Self.resources(id)
        guard let i = all.firstIndex(where: { $0.type == .adjustmentData }) else { return nil }
        let digest = DigestBox()
        do { try await read(BackupFile(name: "", index: i), of: id) { digest.update($0) } } catch { return nil }
        return digest.value
    }

    private final class DigestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var digest = ContentDigest()
        func update(_ d: Data) { lock.withLock { digest.update(d) } }
        var value: String { lock.withLock { digest.finalize() } }
    }

    func read(_ file: BackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws {
        let all = Self.resources(id)
        guard all.indices.contains(file.index) else { throw CocoaError(.fileNoSuchFile) }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let transfer = Transfer()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                transfer.continuation = c
                let request = PHAssetResourceManager.default().requestData(for: all[file.index], options: options) { data in
                    transfer.pass(data, body)
                } completionHandler: { error in transfer.finish(error) }
                transfer.started(request)
            }
        } onCancel: { transfer.fail(CancellationError()) }
    }

    func thumbnail(of id: String) async -> Data? {
        guard let asset = PhotoKitLibrary.fetch([id])[id] else { return nil }
        var image = try? await PreviewRequest.image(for: asset, edge: 360, mode: .highQualityFormat, allowNetwork: NetworkPolicy.shared.allowsOnScreen, timeout: 12).image
        if image == nil { image = try? await PreviewRequest.image(for: asset, edge: 256, mode: .fastFormat).image }
        guard let image else { return nil }
        return image.jpegData(compressionQuality: 0.75)
    }

    /// Photos hands out data as fast as it can read it. Holding up its callback until each piece is on the network
    /// keeps a 5 GB video from piling up in memory.
    private final class Transfer: @unchecked Sendable {
        private let lock = NSLock()
        var continuation: CheckedContinuation<Void, Error>?
        private var request: PHAssetResourceDataRequestID?
        private var hasEnded = false

        func started(_ id: PHAssetResourceDataRequestID) {
            let stop = lock.withLock { request = id; return hasEnded }
            if stop { PHAssetResourceManager.default().cancelDataRequest(id) }
        }

        func pass(_ data: Data, _ body: @escaping @Sendable (Data) async throws -> Void) {
            guard !lock.withLock({ hasEnded }) else { return }
            let done = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                do { try await body(data) } catch { self.fail(error) }
                done.signal()
            }
            done.wait()
        }

        func finish(_ error: Error?) { end(error.map { .failure($0) } ?? .success(())) }

        func fail(_ error: Error) {
            let id = lock.withLock { request }
            end(.failure(error))
            if let id { PHAssetResourceManager.default().cancelDataRequest(id) }
        }

        private func end(_ result: Result<Void, Error>) {
            let c = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard !hasEnded else { return nil }
                hasEnded = true
                defer { continuation = nil }
                return continuation
            }
            c?.resume(with: result)
        }
    }
}
