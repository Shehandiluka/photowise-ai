import Photos
import PhotoWiseCore
import XCTest
@testable import PhotoWiseAI

/// Runs the PhotoKit services against the simulator's real photo library, filled with the drawn pictures in TestAssets.
final class PhotoKitIntegrationTests: XCTestCase {
    private let library = PhotoKitLibrary(), analyzer = PhotoKitAnalyzer()

    override func setUpWithError() throws {
        // A failure, not a skip: a run that never touched the library must not look green.
        guard PhotoKitLibrary.currentAccess() == .full else {
            XCTFail("Photo access is \(PhotoKitLibrary.currentAccess().rawValue), so nothing could be tested")
            throw XCTSkip("no photo access")
        }
    }

    private func all() async throws -> [PhotoAssetRecord] {
        let box = Box()
        try await library.enumerate(batchSize: 7) { await box.add($0) }
        return try await library.details(for: await box.items)
    }

    func testEnumerationReturnsEveryAssetOnceWithDetails() async throws {
        let assets = try await all()
        XCTAssertEqual(assets.count, PHAsset.fetchAssets(with: nil).count)
        XCTAssertEqual(Set(assets.map(\.id)).count, assets.count)
        XCTAssertGreaterThanOrEqual(assets.filter { $0.kind == .video }.count, 3)
        let exact = assets.filter(\.isFileSizeExact).count
        print("INTEGRATION assets=\(assets.count) exactSizes=\(exact) screenshots=\(assets.filter(\.isScreenshot).count) recordings=\(assets.filter(\.isScreenRecording).count) saved=\(assets.filter { $0.traits.contains(.savedFromElsewhere) }.count)")
        XCTAssertGreaterThan(exact, 0, "the size key is no longer readable, so only estimates would be shown")
        XCTAssertTrue(assets.allSatisfy { $0.pixelWidth > 0 && $0.fileSize > 0 })
    }

    func testPreviewAnalysisAndMissingAsset() async throws {
        let assets = try await all()
        for a in assets.prefix(6) {
            let r = try await analyzer.analyze(a, classify: true)
            XCTAssertNotNil(r.record.perceptualHash)
            if a.kind == .image { XCTAssertNotNil(r.record.quality?.sharpness, "a full preview was available") }
        }
        do {
            _ = try await analyzer.analyze(PhotoAssetRecord(id: "nope/L0/001", kind: .image, creationDate: nil, pixelWidth: 1, pixelHeight: 1), classify: false)
            XCTFail("should throw")
        } catch { XCTAssertEqual((error as? AnalysisFailure)?.reason, .missing) }
        let none = await library.existing(["nope/L0/001"])
        XCTAssertTrue(none.isEmpty)
    }

    func testScanOfTheRealLibraryFindsThePlantedGroups() async throws {
        let index = try PhotoIndex.inMemory()
        let engine = ScanEngine(library: library, analyzer: analyzer, index: index)
        let summary = try await engine.scan()
        var lines = ["INTEGRATION scan analyzed=\(summary.analyzed) skipped=\(summary.skipped) unverified=\(summary.unverifiedCandidates) seconds=\(String(format: "%.1f", summary.duration)) similarModel=\(VisionSupport.canFindSimilar)"]
        for t in GroupType.allCases { lines.append("INTEGRATION \(t.rawValue)=\(try await index.reviewGroups(t).map(\.items.count))") }
        let stats = try await index.stats()
        lines.append("INTEGRATION blurry=\(stats.blurry) categories=\(try await index.categoryTotals().map { "\($0.key.rawValue):\($0.value.count)" }.sorted())")
        for p in try await index.list(.all) where p.asset.kind == .image { lines.append("INTEGRATION sharp=\(p.quality?.sharpness ?? -1) overall=\(p.quality?.overall ?? -1) \(p.quality?.findings.map(\.rawValue) ?? [])") }
        print(lines.joined(separator: "\n"))
        XCTAssertEqual(summary.skipped, 0)
        XCTAssertTrue(summary.coversWholeLibrary)
        let exact = try await index.reviewGroups(.exact), near = try await index.reviewGroups(.near)
        // Three pairs are planted; the UI test, which runs first in CI, deletes one copy.
        XCTAssertTrue((2...3).contains(exact.count), "\(exact.count) exact groups")
        XCTAssertTrue(exact.allSatisfy { $0.items.count == 2 })
        XCTAssertGreaterThanOrEqual(near.count, 2)
        XCTAssertGreaterThanOrEqual(stats.blurry, 2)
        XCTAssertLessThanOrEqual(stats.blurry, 6)
        let bursts = try await index.reviewGroups(.burst)
        XCTAssertEqual(bursts.map(\.items.count), [4])
        if VisionSupport.canFindSimilar {
            let similar = try await index.reviewGroups(.similar)
            XCTAssertGreaterThanOrEqual(similar.count, 1)
        }
    }
}

private actor Box {
    var items: [PhotoAssetRecord] = []
    func add(_ x: [PhotoAssetRecord]) { items += x }
}
