import Foundation

// MARK: - What the engine needs from the outside world

public enum LibraryAccess: String, Sendable {
    case notDetermined, denied, restricted, limited, full
    public var canRead: Bool { self == .limited || self == .full }
}

public protocol AssetLibrary: Sendable {
    func access() async -> LibraryAccess
    /// Delivers every visible asset in batches. Must throw rather than return early if it cannot finish.
    func enumerate(batchSize: Int, _ body: @Sendable ([PhotoAssetRecord]) async throws -> Void) async throws
    /// Fills in facts that are slow to read, such as file size. Called only for new or changed assets.
    func details(for assets: [PhotoAssetRecord]) async throws -> [PhotoAssetRecord]
    /// The assets that still exist, keyed by identifier.
    func existing(_ ids: [String]) async -> [String: PhotoAssetRecord]
    /// Asks the system to delete. Returns only once the request has been carried out or refused.
    func delete(_ ids: [String]) async throws
    /// How many of these are in an album the user created.
    func countInUserAlbums(_ ids: [String]) async -> Int
}

extension AssetLibrary {
    public func countInUserAlbums(_ ids: [String]) async -> Int { 0 }
}

public protocol AssetAnalyzer: Sendable {
    /// Throws `AnalysisFailure` for anything that should be reported as skipped.
    func analyze(_ asset: PhotoAssetRecord, classify: Bool) async throws -> (record: ImageAnalysisRecord, isCloudOnly: Bool?)
    /// A digest of the original file bytes, or nil if they are not on this device. Must never download.
    func contentHash(of asset: PhotoAssetRecord) async throws -> String?
    /// Hashes of frames through the video, or nil if it is not on this device. Must never download.
    func videoSignature(of asset: PhotoAssetRecord) async throws -> VideoSignature?
    /// Whether previews that are only in iCloud can be fetched right now.
    func canFetchPreviews() async -> Bool
    /// Whether feature prints can be made right now. When true, items that lack one are analysed again.
    func producesFeaturePrints() async -> Bool
}

extension AssetAnalyzer {
    public func canFetchPreviews() async -> Bool { false }
    public func videoSignature(of asset: PhotoAssetRecord) async throws -> VideoSignature? { nil }
    public func producesFeaturePrints() async -> Bool { false }
}

public struct AnalysisFailure: Error, Sendable {
    public let reason: SkipReason
    public init(_ reason: SkipReason) { self.reason = reason }
}

// MARK: - Progress

public enum ScanStage: String, Sendable, CaseIterable {
    case indexing, analyzing, comparing, grouping
    public var title: String {
        switch self {
        case .indexing: return "Reading your library"
        case .analyzing: return "Looking at photos and videos"
        case .comparing: return "Checking for identical files"
        case .grouping: return "Grouping what matches"
        }
    }
}

public struct ScanProgress: Sendable, Equatable {
    public var stage: ScanStage = .indexing
    public var discovered = 0
    public var analyzed = 0
    public var skipped = 0
    public var remaining = 0
    public var isPaused = false
    /// Seconds. Nil until enough work has been timed for a number to mean something.
    public var estimatedSecondsRemaining: Double?

    public init() {}

    /// Overall progress. Analysis is nearly all of the work, so it gets nearly all of the bar.
    public var fraction: Double {
        switch stage {
        case .indexing: return 0.02
        case .analyzing:
            let done = Double(analyzed + skipped), total = done + Double(remaining)
            return 0.05 + 0.85 * (total > 0 ? done / total : 1)
        case .comparing: return 0.92
        case .grouping: return 0.96
        }
    }
}

public struct ScanSummary: Sendable, Equatable {
    public var totalAssets: Int
    public var analyzed: Int
    public var skipped: Int
    public var skipReasons: [SkipReason: Int]
    public var access: LibraryAccess
    /// Possible exact duplicates whose original bytes were not on the device, so they could not be confirmed.
    public var unverifiedCandidates: Int
    public var duration: TimeInterval

    /// Only true when the app saw everything: full access and nothing skipped.
    public var coversWholeLibrary: Bool { access == .full && skipped == 0 }
}

public enum ScanError: Error, Sendable, Equatable {
    case alreadyRunning
    case noAccess(LibraryAccess)
    /// Full access, a filled index, and yet Photos lists nothing. Treated as a fault, not as an empty library.
    case libraryLooksEmpty
}

public struct ScanOptions: Sendable {
    public var classify: Bool
    public var grouping: GroupingSettings
    public var policy: ProtectionPolicy
    public var retrySkipped: Bool
    public var batchSize: Int
    /// Read before each batch, so the engine can back off when the device is hot or in Low Power Mode.
    public var concurrency: @Sendable () -> Int

    public init(classify: Bool = true, grouping: GroupingSettings = .balanced, policy: ProtectionPolicy = ProtectionPolicy(),
                retrySkipped: Bool = true, batchSize: Int = 64, concurrency: @escaping @Sendable () -> Int = { 4 }) {
        self.classify = classify
        self.grouping = grouping
        self.policy = policy
        self.retrySkipped = retrySkipped
        self.batchSize = batchSize
        self.concurrency = concurrency
    }
}

// MARK: - Engine

/// Runs the scan. The database is the checkpoint: each finished batch is committed, and an asset stays
/// "pending" until its result is saved, so a scan continues where it stopped even after the app is killed.
public actor ScanEngine {
    private let library: AssetLibrary
    private let analyzer: AssetAnalyzer
    private let index: PhotoIndex
    private var isRunning = false
    private var isPaused = false
    private var resumeWaiters: [CheckedContinuation<Void, Never>] = []

    public init(library: AssetLibrary, analyzer: AssetAnalyzer, index: PhotoIndex) {
        self.library = library
        self.analyzer = analyzer
        self.index = index
    }

    public func pause() { isPaused = true }

    public func resume() {
        isPaused = false
        let waiters = resumeWaiters
        resumeWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func checkpoint(_ progress: ScanProgress, _ report: @Sendable (ScanProgress) -> Void) async throws {
        try Task.checkCancellation()
        guard isPaused else { return }
        var p = progress
        p.isPaused = true
        p.estimatedSecondsRemaining = nil
        report(p)
        while isPaused {
            await withTaskCancellationHandler {
                await withCheckedContinuation { c in
                    if isPaused && !Task.isCancelled { resumeWaiters.append(c) } else { c.resume() }
                }
            } onCancel: {
                Task { await self.resume() }
            }
            try Task.checkCancellation()
        }
    }

    /// Only notes what is new, changed or gone, which takes seconds. False when a scan is running, which does the same.
    @discardableResult
    public func updateList(policy: ProtectionPolicy = ProtectionPolicy()) async throws -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        defer { isRunning = false }
        let access = await library.access()
        guard access.canRead else { throw ScanError.noAccess(access) }
        _ = try await list(access: access, policy: policy) { _ in }
        return true
    }

    private func list(access: LibraryAccess, policy: ProtectionPolicy, _ report: @escaping @Sendable (ScanProgress) -> Void) async throws -> Int {
        let pass = try await index.nextPass()
        let library = self.library, index = self.index
        let discovered = Counter()
        try await library.enumerate(batchSize: 500) { batch in
            try Task.checkCancellation()
            let changed = try await index.sync(batch, pass: pass)
            for chunk in changed.chunked(100) {
                try Task.checkCancellation()
                try await index.storePending(try await library.details(for: chunk), pass: pass)
            }
            var p = ScanProgress()
            p.discovered = await discovered.add(batch.count)
            report(p)
        }
        if await discovered.value == 0, access == .full, try await index.stats(policy: policy).totalAssets > 0 { throw ScanError.libraryLooksEmpty }
        try await index.pruneUnseen(pass: pass)
        try await index.requeueStale()
        if await analyzer.canFetchPreviews() { try await index.requeueSmallPreviews() }
        return await discovered.value
    }

    /// Runs, or continues, a scan. Cancel the surrounding task to stop; finished work is kept.
    public func scan(_ options: ScanOptions = ScanOptions(), report: @escaping @Sendable (ScanProgress) -> Void = { _ in }) async throws -> ScanSummary {
        guard !isRunning else { throw ScanError.alreadyRunning }
        isRunning = true
        isPaused = false
        defer { isRunning = false }

        var session = ScanSession(startDate: Date())
        try await index.save(session)
        do {
            let summary = try await run(options, &session, report)
            session.status = summary.coversWholeLibrary ? .completed : .partial
            session.completionDate = Date()
            try await index.save(session)
            return summary
        } catch {
            session.status = error is CancellationError ? .cancelled : .failed
            session.completionDate = Date()
            try? await index.save(session)
            throw error
        }
    }

    private func run(_ options: ScanOptions, _ session: inout ScanSession, _ report: @escaping @Sendable (ScanProgress) -> Void) async throws -> ScanSummary {
        let started = Date()
        let access = await library.access()
        guard access.canRead else { throw ScanError.noAccess(access) }
        var progress = ScanProgress()
        report(progress)

        // 1. Index: note what is new, changed or gone.
        let found = try await list(access: access, policy: options.policy, report)
        if options.retrySkipped {
            try await index.requeueSkipped()
            if await analyzer.producesFeaturePrints() { try await index.requeueMissingFeaturePrints() }
        }

        // 2. Analyse whatever is pending, a bounded number at a time.
        progress.stage = .analyzing
        progress.discovered = found
        var stats = try await index.stats(policy: options.policy)
        progress.analyzed = stats.analyzed
        progress.skipped = stats.skipped
        progress.remaining = stats.pending
        report(progress)

        var timed = 0, busy: TimeInterval = 0
        while true {
            try await checkpoint(progress, report)
            let batch = try await index.pending(limit: options.batchSize)
            if batch.isEmpty { break }
            let t0 = Date()
            let outcomes = try await analyze(batch, classify: options.classify, concurrency: max(1, options.concurrency()))
            try await index.save(outcomes)
            busy += Date().timeIntervalSince(t0)
            timed += batch.count

            let skipped = outcomes.filter { if case .skipped = $0.outcome { return true } else { return false } }.count
            progress.skipped += skipped
            progress.analyzed += outcomes.count - skipped
            progress.remaining = max(0, progress.remaining - outcomes.count)
            session.scannedCount += outcomes.count - skipped
            session.skippedCount += skipped
            session.errorCount += outcomes.filter { if case .skipped(.undecodable) = $0.outcome { return true } else { return false } }.count
            progress.estimatedSecondsRemaining = timed >= 256 && progress.remaining > 0 ? busy / Double(timed) * Double(progress.remaining) : nil
            try await index.save(session)
            report(progress)
        }

        // 3. Hash original bytes, only where another asset has the same type, dimensions and size.
        progress.stage = .comparing
        progress.remaining = 0
        progress.estimatedSecondsRemaining = nil
        report(progress)
        var unverified = 0
        for asset in try await index.exactCandidates() {
            try await checkpoint(progress, report)
            do {
                if let hash = try await analyzer.contentHash(of: asset) {
                    try await index.saveContentHash(hash, for: asset.id)
                } else {
                    unverified += 1
                }
            } catch let e where !(e is CancellationError) && !(e is DatabaseError) {
                unverified += 1
            }
        }

        for asset in try await index.videoSignatureCandidates() {
            try await checkpoint(progress, report)
            do {
                if let s = try await analyzer.videoSignature(of: asset) { try await index.saveVideoSignature(s, for: asset.id) }
            } catch let e where !(e is CancellationError) && !(e is DatabaseError) {}
        }

        // 4. Group.
        progress.stage = .grouping
        report(progress)
        try await checkpoint(progress, report)
        try await regroup(options)

        stats = try await index.stats(policy: options.policy)
        return ScanSummary(totalAssets: stats.totalAssets, analyzed: stats.analyzed, skipped: stats.skipped, skipReasons: stats.skipReasons,
                           access: access, unverifiedCandidates: unverified, duration: Date().timeIntervalSince(started))
    }

    /// Rebuilds groups from saved analysis, e.g. after a deletion or a change of similarity threshold.
    public func regroup(_ options: ScanOptions) async throws {
        let rows = try await index.groupingRows()
        let settings = options.grouping
        // Off the actor, so pause and cancel stay responsive.
        let work = Task.detached(priority: .userInitiated) { GroupingEngine.buildGroups(rows, settings: settings, isCancelled: { Task.isCancelled }) }
        let groups = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        try await index.replaceGroups(groups, policy: options.policy)
    }

    private func analyze(_ batch: [PhotoAssetRecord], classify: Bool, concurrency: Int) async throws -> [(id: String, outcome: PhotoIndex.AnalysisOutcome)] {
        let analyzer = self.analyzer
        return try await withThrowingTaskGroup(of: (String, PhotoIndex.AnalysisOutcome).self) { group in
            var next = batch.makeIterator()
            func addOne() {
                guard let asset = next.next() else { return }
                group.addTask {
                    do {
                        let r = try await analyzer.analyze(asset, classify: classify)
                        return (asset.id, .success(r.record, isCloudOnly: r.isCloudOnly))
                    } catch let failure as AnalysisFailure {
                        try Task.checkCancellation()
                        return (asset.id, .skipped(failure.reason))
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        return (asset.id, .skipped(.undecodable))
                    }
                }
            }
            for _ in 0..<concurrency { addOne() }
            var out: [(id: String, outcome: PhotoIndex.AnalysisOutcome)] = []
            out.reserveCapacity(batch.count)
            while let r = try await group.next() {
                out.append((r.0, r.1))
                addOne()
            }
            return out
        }
    }
}

private actor Counter {
    private(set) var value = 0
    func add(_ n: Int) -> Int { value += n; return value }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
