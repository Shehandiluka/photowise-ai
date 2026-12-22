import XCTest
@testable import PhotoWiseCore

/// A photo library that answers only when told to, so every order of events can be played out.
private final class ScriptedFetcher: ImageFetcher, @unchecked Sendable {
    typealias Image = String
    struct Call { let request: ImageRequest, allowNetwork: Bool, progress: @Sendable (Double) -> Void, deliver: @Sendable (ImageDelivery<String>) -> Void }
    private let lock = NSLock()
    private var _calls: [Call] = [], _cancelled: [ImageRequest] = []
    var calls: [Call] { lock.withLock { _calls } }
    var cancelled: [ImageRequest] { lock.withLock { _cancelled } }

    func fetch(_ request: ImageRequest, allowNetwork: Bool, progress: @escaping @Sendable (Double) -> Void, deliver: @escaping @Sendable (ImageDelivery<String>) -> Void) -> @Sendable () -> Void {
        lock.withLock { _calls.append(Call(request: request, allowNetwork: allowNetwork, progress: progress, deliver: deliver)) }
        return { [weak self] in self?.lock.withLock { self?._cancelled.append(request) } }
    }
}

final class ImagePipelineTests: XCTestCase {
    private let photo = makeAsset("p", width: 4032, height: 3024)
    private func request(_ a: PhotoAssetRecord, _ level: ImageLevel, _ w: Double = 120, _ h: Double = 120, fills: Bool = true) -> ImageRequest {
        ImageRequest(asset: a, level: level, viewWidth: w, viewHeight: h, scale: 3, fills: fills)
    }
    private func full(_ r: ImageRequest, _ name: String) -> ImageDelivery<String> { .init(image: name, size: r.target, isDegraded: false) }

    private func collect(_ s: AsyncStream<ImageEvent<String>>) async -> [String] {
        var out: [String] = []
        for await e in s {
            switch e {
            case .preview(let i): out.append("preview \(i)")
            case .progress(let p): out.append("progress \(p)")
            case .final(let i): out.append("final \(i)")
            case .problem(let p): out.append("problem \(p)")
            }
        }
        return out
    }

    // MARK: Sizes

    func testTargetsCoverEveryScreenPixel() {
        // A square cell of 120 points at 3x shows 360 pixels of the short side.
        let grid = request(photo, .grid).target
        XCTAssertGreaterThanOrEqual(min(grid.width, grid.height), 360)
        XCTAssertLessThan(grid.longEdge, 640, "and not far more than needed")
        let review = request(photo, .review, 190, 260, fills: false).target
        XCTAssertGreaterThanOrEqual(review.width, 570)
        XCTAssertGreaterThan(request(photo, .full, 390, 700, fills: false).target.longEdge, 3000)
    }

    func testTargetsKeepTheShapeAndNeverExceedTheAsset() {
        for (w, h) in [(4032, 3024), (3024, 4032), (12_000, 2000), (640, 480), (90, 120)] {
            let a = makeAsset("x", width: w, height: h)
            for level in ImageLevel.allCases { for fills in [true, false] {
                let t = request(a, level, 390, 500, fills: fills).target
                XCTAssertLessThanOrEqual(t.width, w)
                XCTAssertLessThanOrEqual(t.height, h)
                XCTAssertLessThanOrEqual(t.longEdge, ImageRequest.longEdgeLimit)
                XCTAssertEqual(Double(t.width) / Double(t.height), Double(w) / Double(h), accuracy: 0.02 * Double(w) / Double(h))
            } }
        }
    }

    func testKeysSeparateLevelSizeVersionAndFit() {
        var edited = photo
        edited.modificationDate = day0 + 99
        let all: Set<ImageRequest> = [request(photo, .grid), request(photo, .review), request(photo, .grid, 260, 260), request(photo, .grid, fills: false), request(edited, .grid), request(makeAsset("q"), .grid)]
        XCTAssertEqual(all.count, 6)
        XCTAssertEqual(request(photo, .grid, 120, 120), request(photo, .grid, 119, 119), "nearly equal cells share one picture")
    }

    // MARK: Deliveries

    func testDegradedPictureIsNeverFinal() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), r = request(photo, .review)
        let s = p.events(for: r, allowNetwork: true)
        f.calls[0].deliver(.init(image: "tiny", size: .init(60, 45), isDegraded: true))
        f.calls[0].progress(0.5)
        f.calls[0].deliver(full(r, "sharp"))
        let events = await collect(s)
        XCTAssertEqual(events, ["preview tiny", "progress 0.5", "final sharp"])
    }

    /// The cause of the blurry pictures: with the original in iCloud and downloads off, Photos ends with a tiny copy or nothing.
    func testTinyLocalCopyIsReportedAsNeedingADownload() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), r = request(photo, .grid)
        let a = p.events(for: r, allowNetwork: false)
        f.calls[0].deliver(.init(image: "tiny", size: .init(60, 45), isDegraded: false))
        let first = await collect(a)
        XCTAssertEqual(first, ["preview tiny", "problem needsDownload"])
        let b = p.events(for: r, allowNetwork: false)
        f.calls[1].deliver(.init(image: "tiny", size: .init(60, 45), isDegraded: true))
        f.calls[1].deliver(.init(image: nil, size: .init(0, 0), isDegraded: false, isInCloud: true))
        let second = await collect(b)
        XCTAssertEqual(second, ["preview tiny", "problem needsDownload"])
        XCTAssertEqual(p.usage.count, 0, "nothing blurry may be cached")
        // Trying again with downloads allowed is a new request.
        let c = p.events(for: r, allowNetwork: true)
        XCTAssertTrue(f.calls[2].allowNetwork)
        f.calls[2].deliver(full(r, "sharp"))
        let third = await collect(c)
        XCTAssertEqual(third, ["final sharp"])
    }

    func testOfflineAndMissingAreToldApart() async {
        for problem in [ImageProblem.offline, .missing, .failed] {
            let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f)
            let s = p.events(for: request(photo, .full), allowNetwork: true)
            f.calls[0].deliver(.init(image: nil, size: .init(0, 0), isDegraded: false, problem: problem))
            let e = await collect(s)
            XCTAssertEqual(e, ["problem \(problem)"])
        }
    }

    func testThumbnailIsOnlyAPreviewForALargerView() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), small = request(photo, .grid), large = request(photo, .full, 390, 700, fills: false)
        let a = p.events(for: small, allowNetwork: false)
        f.calls[0].deliver(full(small, "thumb"))
        _ = await collect(a)
        let b = p.events(for: large, allowNetwork: true)
        XCTAssertEqual(f.calls.count, 2, "the large picture is still requested")
        f.calls[1].deliver(full(large, "large"))
        let e = await collect(b)
        XCTAssertEqual(e, ["preview thumb", "final large"])
    }

    // MARK: Sharing, cancelling, reuse

    func testSameRequestIsSharedAndThenCached() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), r = request(photo, .grid)
        let a = p.events(for: r, allowNetwork: false), b = p.events(for: r, allowNetwork: false)
        XCTAssertEqual(f.calls.count, 1)
        f.calls[0].deliver(full(r, "x"))
        let (x, y) = (await collect(a), await collect(b))
        XCTAssertEqual([x, y], [["final x"], ["final x"]])
        let cached = await collect(p.events(for: r, allowNetwork: false))
        XCTAssertEqual(cached, ["final x"])
        XCTAssertEqual(f.calls.count, 1)
    }

    func testRequestIsCancelledWhenTheLastViewLeaves() async throws {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), r = request(photo, .full)
        let one = Task { await collect(p.events(for: r, allowNetwork: true)) }, two = Task { await collect(p.events(for: r, allowNetwork: true)) }
        while f.calls.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        try await Task.sleep(nanoseconds: 30_000_000)
        one.cancel()
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(f.cancelled.isEmpty, "another view still needs it")
        two.cancel()
        _ = await (one.value, two.value)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(f.cancelled, [r])
        XCTAssertEqual(p.usage.inFlight, 0)
        // An answer that arrives anyway is ignored.
        f.calls[0].deliver(full(r, "late"))
        XCTAssertEqual(p.usage.count, 0)
    }

    /// A reused cell cancels one asset and asks for the next. Late answers for the first must not reach the second.
    func testRapidReuseNeverMixesAssetsUp() async throws {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f)
        for i in 0..<300 {
            let r = request(makeAsset("a\(i)"), .grid)
            let t = Task { await collect(p.events(for: r, allowNetwork: false)) }
            while f.calls.count <= i { await Task.yield() }
            if i % 3 != 0 { t.cancel(); _ = await t.value; f.calls[i].deliver(full(r, r.assetID)) } else {
                if i > 0 { f.calls[i - 1].deliver(full(f.calls[i - 1].request, "stale")) }
                f.calls[i].deliver(full(r, r.assetID))
                let e = await t.value
                XCTAssertEqual(e.last, "final a\(i)")
            }
        }
        XCTAssertEqual(p.usage.inFlight, 0)
    }

    // MARK: Cache

    func testEditingAPhotoRetiresItsPictures() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), old = request(photo, .grid)
        let a = p.events(for: old, allowNetwork: false)
        f.calls[0].deliver(full(old, "old"))
        _ = await collect(a)
        var edited = photo
        edited.modificationDate = day0 + 99
        let new = request(edited, .grid), b = p.events(for: new, allowNetwork: false)
        f.calls[1].deliver(full(new, "new"))
        let e = await collect(b)
        XCTAssertEqual(e, ["final new"], "not even as a preview")
        XCTAssertEqual(p.usage.count, 1)
    }

    func testCacheStaysWithinItsLimitAndDropsTheOldest() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f, costLimit: 8 << 20)
        var requests: [ImageRequest] = []
        for i in 0..<60 {
            let r = request(makeAsset("a\(i)"), .grid)
            requests.append(r)
            let s = p.events(for: r, allowNetwork: false)
            f.calls[i].deliver(full(r, "\(i)"))
            _ = await collect(s)
            XCTAssertLessThanOrEqual(p.usage.bytes, 8 << 20)
        }
        let newest = await collect(p.events(for: requests[59], allowNetwork: false))
        XCTAssertEqual(newest, ["final 59"])
        XCTAssertEqual(f.calls.count, 60)
        p.removeAll()
        XCTAssertEqual(p.usage.bytes, 0)
    }

    func testForgettingDeletedAssets() async {
        let f = ScriptedFetcher(), p = ImagePipeline(fetcher: f), r = request(photo, .grid), s = p.events(for: r, allowNetwork: false)
        f.calls[0].deliver(full(r, "x"))
        _ = await collect(s)
        p.forget(["p"])
        XCTAssertEqual(p.usage.count, 0)
    }
}
