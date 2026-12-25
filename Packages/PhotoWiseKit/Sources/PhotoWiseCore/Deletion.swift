import Foundation

/// Something the user has to know, and acknowledge, before a deletion goes ahead.
public enum DeletionWarning: Sendable, Hashable {
    case favorites(Int)
    case hidden(Int)
    case recent(Int)
    /// Every known copy in this many duplicate groups is selected.
    case lastCopies(Int)
}

public struct DeletionPlan: Sendable, Equatable {
    public var assets: [PhotoAssetRecord]
    public var warnings: [DeletionWarning]
    /// Selected earlier, but gone from the library since.
    public var missing: [String]
    /// The library does not allow these to be deleted from this device.
    public var notDeletable: [String]
    /// Edited or otherwise changed since they were selected and analysed.
    public var changed: [String]
    /// How many are in an album the user made. Deleting a copy takes it out of that album too.
    public var inAlbums: Int = 0
    /// For each group that would lose every copy, the one most worth keeping.
    public var lastCopies: [String] = []

    public var totalBytes: Int64 { assets.reduce(0) { $0 + $1.fileSize } }
    public var sizesAreExact: Bool { assets.allSatisfy(\.isFileSizeExact) }
    public var photoCount: Int { assets.filter { $0.kind == .image }.count }
    public var videoCount: Int { assets.count - photoCount }
}

/// Proof that the user saw a specific plan and agreed to it. `DeletionManager` accepts nothing else.
public struct DeletionConfirmation: Sendable {
    let identifiers: Set<String>
    let acknowledged: Set<DeletionWarning>

    /// Create only from the action of the confirmation button.
    public init(userConfirmed plan: DeletionPlan, acknowledging warnings: Set<DeletionWarning>) {
        identifiers = Set(plan.assets.map(\.id))
        acknowledged = warnings
    }
}

public enum DeletionError: Error, Sendable, Equatable {
    case nothingSelected
    case confirmationMismatch
    case warningsNotAcknowledged
    /// Something in the plan was edited or locked after the user saw it. Nothing was deleted.
    case planChanged
    case noAccess
    /// The user tapped Don't Allow in the system dialog. Not a failure.
    case cancelledByUser
}

public struct DeletionReport: Sendable, Equatable {
    public var deleted: [String]
    public var deletedBytes: Int64
    public var failed: [String]
    public var alreadyMissing: [String]
    public var systemMessage: String?
}

/// The only code path in PhotoWise that can delete anything.
public actor DeletionManager {
    private let library: AssetLibrary
    private let index: PhotoIndex
    private let policy: ProtectionPolicy

    public init(library: AssetLibrary, index: PhotoIndex, policy: ProtectionPolicy = ProtectionPolicy()) {
        self.library = library
        self.index = index
        self.policy = policy
    }

    /// Checks a selection against the live library and works out what the user must be told.
    public func plan(for ids: Set<String>, now: Date = Date()) async throws -> DeletionPlan {
        guard !ids.isEmpty else { throw DeletionError.nothingSelected }
        guard await library.access().canRead else { throw DeletionError.noAccess }
        let live = await library.existing(Array(ids))
        var assets: [PhotoAssetRecord] = [], missing: [String] = [], locked: [String] = [], changed: [String] = []
        for id in ids.sorted() {
            guard let current = live[id] else { missing.append(id); continue }
            guard current.canDelete else { locked.append(id); continue }
            guard var known = try await index.asset(id) else { missing.append(id); continue }
            // Any modification since the scan counts: an edited copy is no longer a copy, whatever its size.
            if known.pixelWidth != current.pixelWidth || known.pixelHeight != current.pixelHeight
                || !PhotoIndex.sameInstant(known.modificationDate, current.modificationDate) { changed.append(id); continue }
            known.isFavorite = current.isFavorite
            known.isHidden = current.isHidden
            assets.append(known)
        }
        var counts: [Protection: Int] = [:]
        for a in assets { for p in policy.protections(for: a, now: now) { counts[p, default: 0] += 1 } }
        var warnings: [DeletionWarning] = []
        if let n = counts[.favorite] { warnings.append(.favorites(n)) }
        if let n = counts[.hidden] { warnings.append(.hidden(n)) }
        if let n = counts[.recent] { warnings.append(.recent(n)) }
        let selected = Set(assets.map(\.id))
        let emptied = try await index.duplicateGroups(containing: selected).filter { Set($0.ids).isSubset(of: selected) }
        if !emptied.isEmpty { warnings.append(.lastCopies(emptied.count)) }
        var plan = DeletionPlan(assets: assets, warnings: warnings, missing: missing, notDeletable: locked, changed: changed)
        plan.lastCopies = Array(Set(emptied.compactMap { $0.keep ?? $0.ids.first })).sorted()
        plan.inAlbums = await library.countInUserAlbums(assets.map(\.id))
        return plan
    }

    /// Deletes exactly what was confirmed, then checks with the library what actually happened.
    public func execute(_ plan: DeletionPlan, confirmation: DeletionConfirmation) async throws -> DeletionReport {
        guard !plan.assets.isEmpty else { throw DeletionError.nothingSelected }
        guard Set(plan.assets.map(\.id)) == confirmation.identifiers else { throw DeletionError.confirmationMismatch }
        // Re-planning catches a photo favourited, or a permission removed, while the sheet was open.
        let fresh = try await self.plan(for: confirmation.identifiers)
        guard Set(fresh.warnings).isSubset(of: confirmation.acknowledged) else { throw DeletionError.warningsNotAcknowledged }
        guard fresh.changed.isEmpty, fresh.notDeletable.isEmpty else { throw DeletionError.planChanged }
        let ids = fresh.assets.map(\.id)
        guard !ids.isEmpty else {
            try await index.removeAssets(fresh.missing)
            return DeletionReport(deleted: [], deletedBytes: 0, failed: [], alreadyMissing: fresh.missing, systemMessage: nil)
        }

        var message: String?
        do {
            try await library.delete(ids)
        } catch let e as DeletionError where e == .cancelledByUser {
            throw e
        } catch {
            message = error.localizedDescription
        }

        // Success is what the library says is gone, not what the request returned.
        let remaining = await library.existing(ids)
        let accessible = await library.access().canRead
        let deleted = accessible ? fresh.assets.filter { remaining[$0.id] == nil } : []
        let gone = Set(deleted.map(\.id))
        let failed = ids.filter { !gone.contains($0) }
        let bytes = deleted.reduce(0) { $0 + $1.fileSize }
        if !deleted.isEmpty || !failed.isEmpty {
            try await index.logDeletion(deleted: deleted.count, failed: failed.count, bytes: bytes)
        }
        try await index.removeAssets(deleted.map(\.id) + fresh.missing)
        return DeletionReport(deleted: deleted.map(\.id), deletedBytes: bytes, failed: failed, alreadyMissing: fresh.missing, systemMessage: message)
    }
}
