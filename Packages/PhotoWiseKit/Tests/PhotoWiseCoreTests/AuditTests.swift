import XCTest
@testable import PhotoWiseCore

/// One test per defect found in the v1.1 audit. Each failed on v1.0.0. Numbers match V1.1_PRODUCTION_AUDIT.md.
final class AuditTests: XCTestCase {
    private func analyzer() -> SyntheticAnalyzer {
        SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable), width: 48, height: 36), nil) }
    }

    /// F1. A copy the user edited after the scan is no longer a copy, even if its dimensions are the same.
    func testPhotoEditedAfterTheScanIsLeftOutOfADeletion() async throws {
        let lib = FakeLibrary([makeAsset("a"), makeAsset("b")]), index = try PhotoIndex.inMemory()
        _ = try await ScanEngine(library: lib, analyzer: analyzer(), index: index).scan()
        await lib.set { $0.assets["b"]!.modificationDate = day0 + 5000 }
        let plan = try await DeletionManager(library: lib, index: index).plan(for: ["a", "b"])
        XCTAssertEqual(plan.assets.map(\.id), ["a"])
        XCTAssertEqual(plan.changed, ["b"])
    }

    /// F2. A mark belongs to the picture the user saw, so it goes when the picture changes.
    func testMarkIsDroppedWhenThePhotoChanges() async throws {
        let lib = FakeLibrary([makeAsset("a"), makeAsset("b")]), index = try PhotoIndex.inMemory()
        let engine = ScanEngine(library: lib, analyzer: analyzer(), index: index)
        _ = try await engine.scan()
        try await index.setDecision(.selectedForDeletion, for: ["a", "b"])
        await lib.set { $0.assets["b"]!.modificationDate = day0 + 5000 }
        _ = try await engine.scan()
        let marked = try await index.decisions(.selectedForDeletion).map(\.assetIdentifier)
        XCTAssertEqual(marked, ["a"])
    }

    /// F3. A photo changed while the sheet was open must send the user back to the plan, not be skipped quietly.
    func testChangeWhileConfirmingStopsTheWholeDeletion() async throws {
        let lib = FakeLibrary([makeAsset("a"), makeAsset("b")]), index = try PhotoIndex.inMemory()
        _ = try await ScanEngine(library: lib, analyzer: analyzer(), index: index).scan()
        let manager = DeletionManager(library: lib, index: index)
        let plan = try await manager.plan(for: ["a", "b"])
        await lib.set { $0.assets["b"]!.pixelWidth = 900 }
        do { _ = try await manager.execute(plan, confirmation: .init(userConfirmed: plan, acknowledging: [])); XCTFail("should stop") } catch {}
        let calls = await lib.deleteCalls
        XCTAssertEqual(calls, 0)
    }

    /// F4. Photos can briefly report an empty library. That must not wipe the index, corrections and marks.
    func testSuddenlyEmptyLibraryDoesNotWipeTheIndex() async throws {
        let lib = FakeLibrary((0..<200).map { makeAsset("p\($0)", at: Double($0) * 4000) }), index = try PhotoIndex.inMemory()
        let engine = ScanEngine(library: lib, analyzer: analyzer(), index: index)
        _ = try await engine.scan()
        await lib.set { $0.assets = [:] }
        do { _ = try await engine.scan(); XCTFail("should stop") } catch {}
        let n = try await index.stats().totalAssets
        XCTAssertEqual(n, 200)
    }

    /// F5. iOS can refuse Vision in the background. Such items must be analysed again, not left without a print for good.
    func testMissingFeaturePrintsAreFilledInLater() async throws {
        let lib = FakeLibrary([makeAsset("a"), makeAsset("b", at: 9000)]), index = try PhotoIndex.inMemory()
        _ = try await ScanEngine(library: lib, analyzer: analyzer(), index: index).scan()
        let working = SyntheticAnalyzer { (Synthetic.scene(UInt64($0.id.hashValueStable)), Synthetic.vector(1)) }
        working.makesPrints = true
        let engine = ScanEngine(library: lib, analyzer: working, index: index)
        _ = try await engine.scan()
        XCTAssertEqual(working.count, 2)
        _ = try await engine.scan()
        XCTAssertEqual(working.count, 2, "and only once")
    }
}

final class SmallPreviewTests: XCTestCase {
    /// On mobile data a scan has to make do with tiny copies. On Wi-Fi those items are looked at properly, once.
    func testItemsSeenOnlyAsTinyCopiesAreCheckedAgainWhenPreviewsCanBeFetched() async throws {
        let index = try PhotoIndex.inMemory()
        try await index.storePending([makeAsset("big"), makeAsset("ok"), makeAsset("icon", width: 90, height: 90)], pass: 1)
        try await index.save([("big", 60), ("ok", 512), ("icon", 90)].map { id, edge in (id, .success(ImageAnalysisRecord(assetIdentifier: id, previewEdge: edge), isCloudOnly: true)) })
        try await index.requeueSmallPreviews()
        let waiting = try await index.pending(limit: 10).map(\.id)
        XCTAssertEqual(waiting, ["big"])
    }
}
