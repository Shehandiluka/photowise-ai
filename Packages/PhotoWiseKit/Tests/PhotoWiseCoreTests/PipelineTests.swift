import XCTest
@testable import PhotoWiseCore

private func tempDB() -> String { FileManager.default.temporaryDirectory.appendingPathComponent("pw-\(UUID().uuidString).sqlite").path }
private let scenes = SyntheticAnalyzer { a in (Synthetic.scene(UInt64(a.id.hashValueStable)), nil) }

extension String { var hashValueStable: UInt32 { utf8.reduce(2166136261) { ($0 ^ UInt32($1)) &* 16777619 } } }

func XCTAssertThrowsAsync<T, E: Error & Equatable>(_ expected: E, _ body: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
    do { _ = try await body(); XCTFail("expected \(expected)", file: file, line: line) } catch { XCTAssertEqual(error as? E, expected, file: file, line: line) }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ScanProgress] = []
    func add(_ p: ScanProgress) { lock.withLock { items.append(p) } }
    var all: [ScanProgress] { lock.withLock { items } }
}

final class ScanTests: XCTestCase {
    func testFullScanFindsExactAndNearDuplicates() async throws {
        let saved: AssetTraits = [.deletable, .savedFromElsewhere]
        let lib = FakeLibrary([makeAsset("a1"), makeAsset("a2", at: 50), makeAsset("b1", at: 9000, size: 1), makeAsset("b2", at: 99_000, width: 2016, height: 1512, size: 2, traits: saved), makeAsset("z", at: 5, size: 77)])
        let an = SyntheticAnalyzer(bytes: { $0.id.hasPrefix("a") ? "same" : $0.id }) { (Synthetic.scene(UInt64($0.id.prefix(1).hashValue.magnitude % 1) + UInt64($0.id.utf8.first!)), nil) }
        let index = try PhotoIndex.inMemory(), log = ProgressLog()
        let s = try await ScanEngine(library: lib, analyzer: an, index: index).scan { log.add($0) }
        XCTAssertTrue(s.coversWholeLibrary)
        XCTAssertEqual(s.analyzed, 5)
        let exact = try await index.reviewGroups(.exact), near = try await index.reviewGroups(.near)
        XCTAssertEqual(exact.map { Set($0.items.map(\.id)) }, [["a1", "a2"]])
        XCTAssertEqual(near.map { Set($0.items.map(\.id)) }, [["b1", "b2"]])
        let f = log.all.map(\.fraction)
        XCTAssertEqual(f, f.sorted(), "progress never goes backwards")
        let status = try await index.latestSession()?.status
        XCTAssertEqual(status, .completed)
    }

    func testIncrementalScanOnlyTouchesWhatChanged() async throws {
        let lib = FakeLibrary((0..<120).map { makeAsset("p\($0)", at: Double($0) * 4000) })
        let index = try PhotoIndex.inMemory()
        let first = SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable)), nil) }
        _ = try await ScanEngine(library: lib, analyzer: first, index: index).scan()
        XCTAssertEqual(first.count, 120)
        await lib.set { l in
            l.assets["p3"] = nil
            l.assets["p5"]!.modificationDate = day0 + 1e7
            l.assets["new"] = makeAsset("new", at: 1)
            l.assets["p7"]!.isFavorite = true
        }
        let second = SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable)), nil) }
        _ = try await ScanEngine(library: lib, analyzer: second, index: index).scan()
        XCTAssertEqual(Set(second.analyzed), ["p5", "new"])
        let gone = try await index.asset("p3"), fav = try await index.asset("p7")
        XCTAssertNil(gone)
        XCTAssertEqual(fav?.isFavorite, true)
    }

    func testCancellationKeepsFinishedWorkAndResumesAfterRelaunch() async throws {
        let path = tempDB()
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        let assets = (0..<400).map { makeAsset("p\($0)", at: Double($0) * 4000) }
        let first = SyntheticAnalyzer(delay: 2_000_000) { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
        do {
            let index = try PhotoIndex(path: path)
            let engine = ScanEngine(library: FakeLibrary(assets), analyzer: first, index: index)
            let task = Task { try await engine.scan(ScanOptions(batchSize: 32)) }
            while first.count < 120 { try await Task.sleep(nanoseconds: 1_000_000) }
            task.cancel()
            do { _ = try await task.value; XCTFail("should cancel") } catch { XCTAssertTrue(error is CancellationError) }
            let status = try await index.latestSession()?.status
            XCTAssertEqual(status, .cancelled)
        }
        // A new index on the same file stands in for a fresh launch.
        let index = try PhotoIndex(path: path)
        let done = try await index.stats().analyzed
        XCTAssertGreaterThan(done, 60)
        XCTAssertLessThan(done, 400)
        let second = SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
        let s = try await ScanEngine(library: FakeLibrary(assets), analyzer: second, index: index).scan()
        XCTAssertEqual(second.count, 400 - done, "only unfinished assets are analysed again")
        XCTAssertEqual(s.analyzed, 400)
    }

    func testTerminatedScanIsReportedAsInterrupted() async throws {
        let index = try PhotoIndex.inMemory()
        try await index.save(ScanSession(startDate: day0, status: .running))
        let flagged = try await index.markInterruptedSessions(), status = try await index.latestSession()?.status
        XCTAssertTrue(flagged)
        XCTAssertEqual(status, .interrupted)
    }

    func testPauseStopsWorkAndResumeFinishes() async throws {
        let an = SyntheticAnalyzer(delay: 1_000_000) { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
        let index = try PhotoIndex.inMemory(), log = ProgressLog()
        let engine = ScanEngine(library: FakeLibrary((0..<300).map { makeAsset("p\($0)", at: Double($0) * 4000) }), analyzer: an, index: index)
        let task = Task { try await engine.scan(ScanOptions(batchSize: 16)) { log.add($0) } }
        while an.count < 40 { try await Task.sleep(nanoseconds: 1_000_000) }
        await engine.pause()
        while log.all.last?.isPaused != true { try await Task.sleep(nanoseconds: 1_000_000) }
        let frozen = an.count
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(an.count, frozen)
        await engine.resume()
        let s = try await task.value
        XCTAssertEqual(s.analyzed, 300)
    }

    func testCancelWhilePaused() async throws {
        let an = SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
        let log = ProgressLog()
        let engine = ScanEngine(library: FakeLibrary((0..<50).map { makeAsset("p\($0)") }), analyzer: an, index: try PhotoIndex.inMemory())
        let task = Task { try await engine.scan(ScanOptions(batchSize: 1)) { p in log.add(p); if p.analyzed == 1 { Task { await engine.pause() } } } }
        while log.all.last?.isPaused != true { try await Task.sleep(nanoseconds: 1_000_000) }
        task.cancel()
        do { _ = try await task.value; XCTFail("should cancel") } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testConcurrencyIsBounded() async throws {
        let an = SyntheticAnalyzer(delay: 500_000) { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
        _ = try await ScanEngine(library: FakeLibrary((0..<200).map { makeAsset("p\($0)", at: Double($0) * 4000) }), analyzer: an, index: try PhotoIndex.inMemory()).scan(ScanOptions(concurrency: { 3 }))
        XCTAssertLessThanOrEqual(an.peak, 3)
        XCTAssertGreaterThan(an.peak, 1)
    }

    func testCloudOnlyAndMissingAssetsAreReportedNotHidden() async throws {
        let an = SyntheticAnalyzer { a in
            if a.id == "cloud" { throw AnalysisFailure(.cloudOnly) }
            if a.id == "gone" { throw AnalysisFailure(.missing) }
            if a.id == "odd" { throw CocoaError(.fileReadCorruptFile) }
            return (Synthetic.scene(1), nil)
        }
        let index = try PhotoIndex.inMemory()
        let engine = ScanEngine(library: FakeLibrary(["ok", "cloud", "gone", "odd"].map { makeAsset($0) }), analyzer: an, index: index)
        let s = try await engine.scan()
        XCTAssertFalse(s.coversWholeLibrary)
        XCTAssertEqual(s.skipReasons, [.cloudOnly: 1, .missing: 1, .undecodable: 1])
        let status = try await index.latestSession()?.status, cloud = try await index.asset("cloud")
        XCTAssertEqual(status, .partial)
        XCTAssertEqual(cloud?.isCloudOnly, true)
        // Skipped assets get another chance next time.
        _ = try await engine.scan()
        XCTAssertEqual(an.analyzed.filter { $0 == "cloud" }.count, 2)
        XCTAssertEqual(an.analyzed.filter { $0 == "ok" }.count, 1)
    }

    func testLimitedAccessIsNeverAWholeLibraryScan() async throws {
        let lib = FakeLibrary([makeAsset("a")])
        await lib.set { $0.level = .limited }
        let s = try await ScanEngine(library: lib, analyzer: scenes, index: try PhotoIndex.inMemory()).scan()
        XCTAssertEqual(s.skipped, 0)
        XCTAssertFalse(s.coversWholeLibrary)
    }

    func testDeniedAccessThrowsAndKeepsTheIndex() async throws {
        let lib = FakeLibrary([makeAsset("a")]), index = try PhotoIndex.inMemory()
        let engine = ScanEngine(library: lib, analyzer: scenes, index: index)
        _ = try await engine.scan()
        await lib.set { $0.level = .denied }
        await XCTAssertThrowsAsync(ScanError.noAccess(.denied)) { try await engine.scan() }
        let n = try await index.stats().totalAssets
        XCTAssertEqual(n, 1)
    }

    func testFailedEnumerationDoesNotPrune() async throws {
        let lib = FakeLibrary((0..<1200).map { makeAsset("p\($0)", at: Double($0) * 4000) }), index = try PhotoIndex.inMemory()
        let an = SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
        let engine = ScanEngine(library: lib, analyzer: an, index: index)
        _ = try await engine.scan()
        await lib.set { $0.failEnumerationAfter = 500 }
        do { _ = try await engine.scan(); XCTFail("should fail") } catch {}
        let n = try await index.stats().totalAssets
        XCTAssertEqual(n, 1200)
    }

    func testExactCandidatesWithoutLocalBytesAreCountedAsUnverified() async throws {
        let an = SyntheticAnalyzer(bytes: { _ in nil }) { (Synthetic.scene(UInt64($0.id.hashValueStable)), nil) }
        let index = try PhotoIndex.inMemory()
        let s = try await ScanEngine(library: FakeLibrary([makeAsset("a"), makeAsset("b", at: 60)]), analyzer: an, index: index).scan()
        XCTAssertEqual(s.unverifiedCandidates, 2)
        let g = try await index.reviewGroups(.exact)
        XCTAssertTrue(g.isEmpty)
    }
}

final class IndexTests: XCTestCase {
    func testEverythingPersistsAcrossReopen() async throws {
        let path = tempDB()
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        var original = makeAsset("a", kind: .video, favorite: true, hidden: true, traits: [.deletable, .edited], burst: "b", duration: 12.5)
        original.isCloudOnly = true
        let q = QualityEngine.analyze(Synthetic.scene(1), pixelWidth: 100, pixelHeight: 100)
        do {
            let index = try PhotoIndex(path: path)
            try await index.storePending([original, makeAsset("b"), makeAsset("c")], pass: 1)
            try await index.save([("b", .success(ImageAnalysisRecord(assetIdentifier: "b", perceptualHash: .max, differenceHash: 1 << 63, featurePrint: Synthetic.vector(1), quality: q, faceQuality: 0.5, category: .food), isCloudOnly: false))])
            try await index.saveContentHash("ff", for: "b")
            try await index.setDecision(.selectedForDeletion, for: ["c"], at: day0)
            try await index.correctCategory(.pets, for: "b")
        }
        let index = try PhotoIndex(path: path)
        let a = try await index.asset("a"), row = try await index.groupingRows().first, d = try await index.decisions(.selectedForDeletion)
        XCTAssertEqual(a, original)
        XCTAssertEqual(row?.analysis.perceptualHash, .max)
        XCTAssertEqual(row?.analysis.differenceHash, 1 << 63)
        XCTAssertEqual(row?.analysis.featurePrint, Synthetic.vector(1))
        XCTAssertEqual(row?.analysis.quality, q)
        XCTAssertEqual(row?.contentHash, "ff")
        XCTAssertEqual(d.map(\.assetIdentifier), ["c"])
        let pets = try await index.list(.category(.pets)), food = try await index.list(.category(.food))
        XCTAssertEqual(pets.map(\.id), ["b"], "the user's correction wins")
        XCTAssertTrue(food.isEmpty)
    }

    func testDashboardNumbers() async throws {
        let index = try PhotoIndex.inMemory()
        let list = [makeAsset("a", size: 100), makeAsset("b", size: 100), makeAsset("c", size: 90), makeAsset("fav", size: 1000, favorite: true),
                    makeAsset("v", kind: .video, size: 5000, exact: false), makeAsset("shot", size: 7, traits: [.deletable, .screenshot])]
        try await index.storePending(list, pass: 1)
        func g(_ t: GroupType, _ ids: [String], keep: String) -> DuplicateGroup { DuplicateGroup(type: t, members: ids.map { .init(assetIdentifier: $0, similarity: 1) }, confidence: 1, recommendedKeepIdentifier: keep) }
        try await index.replaceGroups([g(.exact, ["a", "b"], keep: "a"), g(.near, ["a", "b", "c", "fav"], keep: "a"), g(.similar, ["a", "shot"], keep: "a")])
        let s = try await index.stats()
        XCTAssertEqual([s.totalAssets, s.images, s.videos, s.screenshots, s.exactSizeCount], [6, 5, 1, 1, 5])
        XCTAssertEqual(s.imageBytes, 1297)
        XCTAssertEqual(s.videoBytes, 5000)
        XCTAssertEqual(s.potentialSavings, 190, "b once, c once; favorites and similar photos never count")
        XCTAssertEqual(s.extraCopies, 2)
        let first = try await index.reviewGroups(.near)[0]
        try await index.markReviewed(first.id)
        let after = try await index.stats()
        XCTAssertEqual(after.potentialSavings, 100)
        XCTAssertNil(after.groupCounts[.near])
    }

    func testRemovingAssetsDissolvesSingleMemberGroups() async throws {
        let index = try PhotoIndex.inMemory()
        try await index.storePending(["a", "b", "c"].map { makeAsset($0) }, pass: 1)
        try await index.replaceGroups([DuplicateGroup(type: .exact, members: ["a", "b"].map { .init(assetIdentifier: $0, similarity: 1) }, confidence: 1, recommendedKeepIdentifier: "a")])
        try await index.removeAssets(["b"])
        let g = try await index.reviewGroups(.exact)
        XCTAssertTrue(g.isEmpty)
    }

    func testGroupIdentityFollowsMembership() {
        func g(_ ids: [String]) -> String { DuplicateGroup(type: .near, members: ids.map { .init(assetIdentifier: $0, similarity: 1) }, confidence: 1).id }
        XCTAssertEqual(g(["a", "b"]), g(["b", "a"]))
        XCTAssertNotEqual(g(["a", "b"]), g(["a", "b", "c"]))
    }
}

final class DeletionTests: XCTestCase {
    private let old = Date(timeIntervalSince1970: 1_800_000_000)

    private func setup(_ assets: [PhotoAssetRecord], groups: [DuplicateGroup] = []) async throws -> (FakeLibrary, PhotoIndex, DeletionManager) {
        let lib = FakeLibrary(assets), index = try PhotoIndex.inMemory()
        try await index.storePending(assets, pass: 1)
        try await index.replaceGroups(groups)
        return (lib, index, DeletionManager(library: lib, index: index))
    }
    private func exact(_ ids: [String]) -> DuplicateGroup { DuplicateGroup(type: .exact, members: ids.map { .init(assetIdentifier: $0, similarity: 1) }, confidence: 1, recommendedKeepIdentifier: ids[0]) }

    func testHappyPathVerifiesAndUpdatesEverything() async throws {
        let (lib, index, m) = try await setup([makeAsset("a", size: 10), makeAsset("b", size: 20), makeAsset("c", size: 30)], groups: [exact(["a", "b"])])
        let plan = try await m.plan(for: ["b"])
        XCTAssertEqual(plan.totalBytes, 20)
        XCTAssertTrue(plan.warnings.isEmpty)
        let r = try await m.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: []))
        XCTAssertEqual(r.deleted, ["b"])
        XCTAssertEqual(r.deletedBytes, 20)
        let left = await lib.assets.keys.sorted(), s = try await index.stats(), groups = try await index.reviewGroups(.exact)
        XCTAssertEqual(left, ["a", "c"])
        XCTAssertEqual(s.deletedCount, 1)
        XCTAssertEqual(s.totalAssets, 2)
        XCTAssertTrue(groups.isEmpty)
    }

    func testWarningsMustBeAcknowledged() async throws {
        let recent = PhotoAssetRecord(id: "new", kind: .image, creationDate: Date(), pixelWidth: 10, pixelHeight: 10)
        let (lib, _, m) = try await setup([makeAsset("a", favorite: true), makeAsset("b"), recent], groups: [exact(["a", "b"])])
        let plan = try await m.plan(for: ["a", "b", "new"])
        XCTAssertEqual(Set(plan.warnings), [.favorites(1), .recent(1), .lastCopies(1)])
        XCTAssertEqual(plan.lastCopies.count, 1, "one copy to rescue per emptied group")
        XCTAssertTrue(plan.assets.contains { $0.id == plan.lastCopies.first })
        await XCTAssertThrowsAsync(DeletionError.warningsNotAcknowledged) { try await m.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: [.favorites(1)])) }
        let calls = await lib.deleteCalls
        XCTAssertEqual(calls, 0)
        let r = try await m.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: Set(plan.warnings)))
        XCTAssertEqual(r.deleted.count, 3)
    }

    func testConfirmationIsTiedToThePlanTheUserSaw() async throws {
        let (lib, _, m) = try await setup([makeAsset("a"), makeAsset("b")])
        let small = try await m.plan(for: ["a"]), big = try await m.plan(for: ["a", "b"])
        await XCTAssertThrowsAsync(DeletionError.confirmationMismatch) { try await m.execute(big, confirmation: .init(userConfirmed: small, acknowledging: [])) }
        let calls = await lib.deleteCalls
        XCTAssertEqual(calls, 0)
    }

    func testFavoritingWhileTheSheetIsOpenStopsTheDeletion() async throws {
        let (lib, _, m) = try await setup([makeAsset("a")])
        let plan = try await m.plan(for: ["a"])
        await lib.set { $0.assets["a"]!.isFavorite = true }
        await XCTAssertThrowsAsync(DeletionError.warningsNotAcknowledged) { try await m.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: [])) }
    }

    func testPartialFailureIsReportedHonestly() async throws {
        let (lib, index, m) = try await setup([makeAsset("a", size: 10), makeAsset("b", size: 20)])
        await lib.set { $0.undeletable = ["b"] }
        let plan = try await m.plan(for: ["a", "b"])
        let r = try await m.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: []))
        XCTAssertEqual(r.deleted, ["a"])
        XCTAssertEqual(r.failed, ["b"])
        XCTAssertEqual(r.deletedBytes, 10)
        XCTAssertNotNil(r.systemMessage)
        let b = try await index.asset("b"), log = try await index.deletionLog()
        XCTAssertNotNil(b)
        XCTAssertEqual(log.map(\.failedCount), [1])
    }

    func testSystemDialogCancelledChangesNothing() async throws {
        let (lib, index, m) = try await setup([makeAsset("a")])
        await lib.set { $0.userCancels = true }
        let plan = try await m.plan(for: ["a"])
        await XCTAssertThrowsAsync(DeletionError.cancelledByUser) { try await m.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: [])) }
        let a = try await index.asset("a"), log = try await index.deletionLog()
        XCTAssertNotNil(a)
        XCTAssertTrue(log.isEmpty)
    }

    func testReviewCountMatchesWhatWaits() async throws {
        let (_, index, _) = try await setup(["a", "b", "c", "d"].map { makeAsset($0) }, groups: [exact(["a", "b"]), exact(["c", "d"])])
        let before = try await index.waitingGroupCount([.exact, .near])
        try await index.markReviewed(exact(["a", "b"]).id)
        let after = try await index.waitingGroupCount([.exact, .near])
        XCTAssertEqual([before, after], [2, 1])
    }

    func testRevalidationDropsMissingLockedAndChangedAssets() async throws {
        let (lib, _, m) = try await setup(["ok", "gone", "locked", "cropped"].map { makeAsset($0) })
        await lib.set { l in
            l.assets["gone"] = nil
            l.assets["locked"]!.traits = []
            l.assets["cropped"]!.pixelWidth = 900
        }
        let p = try await m.plan(for: ["ok", "gone", "locked", "cropped"])
        XCTAssertEqual(p.assets.map(\.id), ["ok"])
        XCTAssertEqual([p.missing, p.notDeletable, p.changed], [["gone"], ["locked"], ["cropped"]])
    }

    func testRevokedPermissionStopsPlanning() async throws {
        let (lib, _, m) = try await setup([makeAsset("a")])
        await lib.set { $0.level = .denied }
        await XCTAssertThrowsAsync(DeletionError.noAccess) { try await m.plan(for: ["a"]) }
        await XCTAssertThrowsAsync(DeletionError.nothingSelected) { try await m.plan(for: []) }
    }

    func testKeepRecommendedNeverTouchesProtectedPhotos() {
        let items = [makeAsset("keep"), makeAsset("x"), makeAsset("fav", favorite: true), makeAsset("hid", hidden: true), makeAsset("lock", traits: []),
                     PhotoAssetRecord(id: "new", kind: .image, creationDate: old, pixelWidth: 1, pixelHeight: 1, traits: [.deletable]),
                     PhotoAssetRecord(id: "undated", kind: .image, creationDate: nil, pixelWidth: 1, pixelHeight: 1, traits: [.deletable])]
        var g = exact(items.map(\.id))
        let review = ReviewGroup(group: g, items: items.map { ReviewItem(asset: $0, quality: nil, similarity: 1) })
        XCTAssertEqual(ProtectionPolicy().suggestedSelection(in: review, now: old + 86_400), ["x"])
        for level in [MatchConfidence.possible, .low] {
            g.level = level
            XCTAssertTrue(ProtectionPolicy().suggestedSelection(in: ReviewGroup(group: g, items: review.items), now: old + 86_400).isEmpty, "unsure groups must be marked by hand")
        }
        g.level = .identical
        g.recommendedKeepIdentifier = nil
        XCTAssertTrue(ProtectionPolicy().suggestedSelection(in: ReviewGroup(group: g, items: review.items), now: old).isEmpty)
    }
}
