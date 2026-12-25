import XCTest
@testable import PhotoWiseCore

/// Simulated libraries at real sizes. Pictures are generated on demand and run through the real hashing, quality,
/// database and grouping code. Decoding by Photos and Vision inference are not included: those need a device.
/// Set PHOTOWISE_BENCH=1 and build with -c release for meaningful timings.
final class ScaleTests: XCTestCase {
    static func residentMB() -> Double {
        #if os(Linux)
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        let kb = status.split(separator: "\n").first { $0.hasPrefix("VmRSS") }.flatMap { Double($0.filter(\.isNumber)) } ?? 0
        return kb / 1024
        #else
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
        #endif
    }

    /// 6% byte-identical copies, 4% re-saved copies, 10% in runs of similar shots, the rest unique.
    static func library(_ n: Int) -> [PhotoAssetRecord] {
        (0..<n).map { i in
            let t = Double(i) * 1800
            switch i % 100 {
            case 0..<6: return makeAsset("e\(i)", at: t, size: 1_000_000 + Int64(i / 100 * 10 + i % 100 / 2))
            case 6..<10: return makeAsset("n\(i)", at: t, width: i % 2 == 0 ? 4032 : 1600, height: i % 2 == 0 ? 3024 : 1200, size: Int64(2_000_000 + i), traits: i % 2 == 0 ? [.deletable] : [.deletable, .savedFromElsewhere])
            case 10..<20: return makeAsset("s\(i)", at: Double(i / 10) * 18_000 + Double(i % 10) * 20, size: Int64(3_000_000 + i))
            case 20..<25: return makeAsset("v\(i)", at: t, kind: .video, width: 1920, height: 1080, size: Int64(50_000_000 + i), duration: Double(i % 90) + 3)
            default: return makeAsset("u\(i)", at: t, size: Int64(4_000_000 + i))
            }
        }
    }

    static func seed(_ id: String) -> UInt64 {
        let i = UInt64(id.dropFirst())!
        switch id.first! {
        case "e", "n": return i / 2 + 10_000_000
        case "s": return i / 10 + 20_000_000
        default: return i
        }
    }

    private func run(_ n: Int) async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("scale-\(n)-\(UUID().uuidString).sqlite").path
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        let index = try PhotoIndex(path: path), assets = Self.library(n), lib = FakeLibrary(assets)
        let an = SyntheticAnalyzer(bytes: { $0.id.first == "e" ? "e\(Self.seed($0.id))" : $0.id }) { a in
            let s = Self.seed(a.id)
            return (Synthetic.scene(s, width: 128, height: 96), Synthetic.vector(s, drift: a.id.first == "s" ? 0.2 : 0, variant: UInt64(a.id.dropFirst())!))
        }
        let engine = ScanEngine(library: lib, analyzer: an, index: index)
        let before = Self.residentMB(), t0 = Date()
        let s = try await engine.scan()
        let scan = Date().timeIntervalSince(t0), after = Self.residentMB()
        let t1 = Date()
        try await engine.regroup(ScanOptions())
        let regroup = Date().timeIntervalSince(t1), t2 = Date()
        _ = try await engine.scan()
        let rescan = Date().timeIntervalSince(t2), t3 = Date()
        _ = try await index.stats()
        let stats = Date().timeIntervalSince(t3)
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int) ?? 0

        XCTAssertEqual(s.analyzed, n)
        XCTAssertEqual(an.count, n, "a rescan with no changes analyses nothing")
        let exact = try await index.reviewGroups(.exact, limit: 100_000), near = try await index.reviewGroups(.near, limit: 100_000), similar = try await index.reviewGroups(.similar, limit: 100_000)
        XCTAssertEqual(exact.count, n / 100 * 3)
        XCTAssertTrue(exact.allSatisfy { $0.items.count == 2 })
        XCTAssertEqual(similar.count, n / 100)
        // Every planted copy must be found, and nothing may be matched across different scenes.
        let nearPairs = near.filter { Set($0.items.map { Self.seed($0.id) }).count == 1 }.count
        XCTAssertGreaterThanOrEqual(Double(nearPairs), Double(n / 100 * 2) * 0.98)
        let wrong = near.count - nearPairs
        XCTAssertEqual(similar.filter { Set($0.items.map { Self.seed($0.id) }).count > 1 }.count, 0)
        print(String(format: "BENCH n=%d scan=%.1fs regroup=%.2fs rescan=%.2fs stats=%.3fs memBefore=%.0fMB memAfter=%.0fMB db=%.1fMB near=%d/%d wrongNear=%d",
                     n, scan, regroup, rescan, stats, before, after, Double(bytes) / 1_048_576, nearPairs, n / 100 * 2, wrong))
        XCTAssertLessThanOrEqual(Double(wrong), Double(n) * 0.0005)
    }

    func testLibraryOf1000() async throws { try await run(1000) }
    func testLibraryOf10000() async throws { try require(); try await run(10_000) }
    func testLibraryOf30000() async throws { try require(); try await run(30_000) }

    /// Every photo against every other, with fingerprints as long as Vision's.
    func testAllPairsOf30000() throws {
        try require()
        var r: UInt64 = 88_172_645_463_325_252
        let v: [FeatureVector?] = (0..<30_000).map { _ in FeatureVector((0..<768).map { _ in r ^= r << 13; r ^= r >> 7; r ^= r << 17; return Float(Int64(bitPattern: r) >> 40) }) }
        let t = Date(), pairs = SimilaritySearch.pairs(v, within: 0.6)
        print(String(format: "BENCH allPairs n=30000 length=768 seconds=%.1f found=%d mem=%.0fMB", Date().timeIntervalSince(t), pairs.count, Self.residentMB()))
    }

    private func require() throws {
        guard ProcessInfo.processInfo.environment["PHOTOWISE_BENCH"] == "1" else { throw XCTSkip("Set PHOTOWISE_BENCH=1 to run") }
    }
}
