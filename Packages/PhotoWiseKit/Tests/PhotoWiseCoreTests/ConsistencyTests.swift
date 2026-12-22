import XCTest
@testable import PhotoWiseCore

final class ConsistencyTests: XCTestCase {
    private func filled() async throws -> PhotoIndex {
        let index = try PhotoIndex.inMemory()
        try await index.storePending([
            makeAsset("a", size: 100), makeAsset("b", at: 10, size: 100), makeAsset("shot", at: 86_400 * 400, size: 7, favorite: true, traits: [.deletable, .screenshot]),
            makeAsset("live", size: 50, traits: [.deletable, .livePhoto]), makeAsset("v", kind: .video, size: 5000), makeAsset("w", at: 5, kind: .video, size: 4000),
        ], pass: 1)
        let r = { (id: String) in ImageAnalysisRecord(assetIdentifier: id, perceptualHash: 1, differenceHash: 1, category: id == "a" ? .food : .other) }
        try await index.save([("a", .success(r("a"), isCloudOnly: false)), ("b", .success(r("b"), isCloudOnly: true)), ("v", .success(r("v"), isCloudOnly: true)), ("shot", .success(r("shot"), isCloudOnly: nil))])
        return index
    }

    /// Every way of slicing the library must add up to the same total.
    func testAllSlicesAddUp() async throws {
        let s = try await filled().stats()
        XCTAssertEqual(s.totalAssets, 6)
        XCTAssertEqual(s.images + s.videos, s.totalAssets)
        XCTAssertEqual(s.otherPhotos + s.screenshots, s.images, "screenshots are photos")
        XCTAssertEqual(s.otherPhotoBytes + s.screenshotBytes + s.videoBytes, s.totalBytes)
        XCTAssertEqual(s.analyzed + s.pending + s.skipped, s.totalAssets)
        XCTAssertEqual(s.localOriginals + s.cloudOriginals + s.unknownLocation, s.totalAssets)
        XCTAssertEqual([s.localOriginals, s.cloudOriginals], [1, 2])
        XCTAssertEqual([s.localBytes, s.cloudBytes], [100, 5100])
    }

    func testCategoriesAndYearsCountEachAssetOnce() async throws {
        let index = try await filled()
        let categories = try await index.categoryTotals().values.reduce(0) { $0 + $1.count }
        let years = try await index.countsByYear().reduce(0) { $0 + $1.count }
        XCTAssertEqual(categories, 4, "one category per analysed asset")
        XCTAssertEqual(years, 6)
    }

    func testGroupTotalsCountDistinctAssetsAndKinds() async throws {
        let index = try await filled()
        func g(_ t: GroupType, _ ids: [String], _ kind: MediaKind) -> DuplicateGroup { DuplicateGroup(type: t, members: ids.map { .init(assetIdentifier: $0, similarity: 1) }, confidence: 1, level: kind == .video ? .possible : .high, kind: kind, recommendedKeepIdentifier: ids[0]) }
        try await index.replaceGroups([g(.near, ["a", "b"], .image), g(.near, ["a", "live"], .image), g(.near, ["v", "w"], .video)])
        let t = try await index.groupTotals()
        XCTAssertEqual(t.first { $0.kind == .image }.map { [$0.groups, $0.items, Int($0.extraBytes)] }, [2, 3, 150])
        XCTAssertEqual(t.first { $0.kind == .video }.map { [$0.groups, $0.items] }, [1, 2])
        let videos = try await index.reviewGroups(.near, kind: .video)
        XCTAssertEqual(videos.map(\.group.level), [.possible])
        XCTAssertEqual(t.first { $0.kind == .video }?.extraBytes, 0, "an unsure match promises no space")
        for order in GroupOrder.allCases { let n = try await index.reviewGroups(.near, order: order).count; XCTAssertEqual(n, 3) }
    }

    func testLibrarySearchFiltersAndOrders() async throws {
        let index = try await filled()
        func ids(_ change: (inout LibraryQuery) -> Void) async throws -> [String] { var q = LibraryQuery(); change(&q); return try await index.list(.library(q)).map(\.id) }
        var r = try await ids { $0.media = .videos; $0.order = .largest }
        XCTAssertEqual(r, ["v", "w"])
        r = try await ids { $0.facts = [.inCloud]; $0.order = .smallest }
        XCTAssertEqual(r, ["b", "v"])
        r = try await ids { $0.search = "food" }
        XCTAssertEqual(r, ["a"])
        r = try await ids { $0.search = "screenshots 2024" }
        XCTAssertEqual(r, ["shot"])
        r = try await ids { $0.search = "nov videos" }
        XCTAssertEqual(Set(r), ["v", "w"])
        r = try await ids { $0.search = "zebra" }
        XCTAssertEqual(r, [], "an unknown word finds nothing rather than everything")
        r = try await ids { $0.search = "'; DROP TABLE assets; --" }
        XCTAssertEqual(r, [])
        let all = try await index.stats().totalAssets
        XCTAssertEqual(all, 6)
        for order in LibraryQuery.Order.allCases { r = try await ids { $0.order = order }; XCTAssertEqual(r.count, 6) }
    }

    /// A phone updating from 1.x keeps its marks, reviews and corrections, and has its items checked again.
    func testUpgradeFromVersion1KeepsUserData() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("v1-\(UUID().uuidString).sqlite").path
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        do {
            let db = try SQLiteConnection(path: path)
            try PhotoIndex.createV1(db)
            try db.execute("""
            INSERT INTO assets(id,kind,width,height,duration,size,size_exact,favorite,hidden,traits,status) VALUES('a',1,10,10,0,5,1,0,0,32,1),('b',2,10,10,3,6,1,0,0,32,1);
            INSERT INTO analysis(asset_id,reliable,version,category) VALUES('a',1,1,'other'),('b',1,1,NULL);
            INSERT INTO corrections VALUES('a','pets'); INSERT INTO decisions VALUES('a','selectedForDeletion',1);
            INSERT INTO groups(id,type,confidence,reasons) VALUES('g','near',1,''); INSERT INTO group_members VALUES('g','a',0,1),('g','b',1,1); INSERT INTO reviewed_groups VALUES('g',1);
            INSERT INTO deletions(date,deleted,failed,bytes) VALUES(1,3,0,99);
            """)
        }
        for _ in 0..<2 { // Opening twice must be harmless.
            let index = try PhotoIndex(path: path), s = try await index.stats()
            XCTAssertEqual([s.totalAssets, s.deletedCount], [2, 3])
            let marked = try await index.decisions(.selectedForDeletion), pets = try await index.list(.category(.pets)), g = try await index.reviewGroups(.near, includeReviewed: true)
            XCTAssertEqual(marked.map(\.assetIdentifier), ["a"])
            XCTAssertEqual(pets.map(\.id), ["a"])
            XCTAssertEqual(g.count, 1)
        }
        let index = try PhotoIndex(path: path)
        try await index.requeueStale()
        let pending = try await index.stats().pending, marked = try await index.decisions(.selectedForDeletion)
        XCTAssertEqual(pending, 2)
        XCTAssertEqual(marked.count, 1)
    }

    func testVideoSignaturesAreAskedForOnlyWhereTheyCanHelp() async throws {
        let index = try PhotoIndex.inMemory()
        let v = [("a", 30.0), ("b", 30.1), ("c", 60.0), ("d", 90.0)].map { makeAsset($0.0, kind: .video, width: 1920, height: 1080, duration: $0.1) }
        try await index.storePending(v, pass: 1)
        try await index.save(v.map { ($0.id, .success(ImageAnalysisRecord(assetIdentifier: $0.id), isCloudOnly: nil)) })
        var ids = try await index.videoSignatureCandidates().map(\.id)
        XCTAssertEqual(ids, ["a", "b"])
        try await index.saveVideoSignature(VideoSignature(frames: [1, 2, nil, 4, 5]), for: "a")
        ids = try await index.videoSignatureCandidates().map(\.id)
        XCTAssertEqual(ids, ["b"])
        let row = try await index.groupingRows().first { $0.asset.id == "a" }
        XCTAssertEqual(row?.video, VideoSignature(frames: [1, 2, nil, 4, 5]))
    }
}
