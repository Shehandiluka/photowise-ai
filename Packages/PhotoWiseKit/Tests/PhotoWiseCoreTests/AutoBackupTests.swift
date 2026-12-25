import Foundation
import XCTest
@testable import PhotoWiseCore

/// Behaves like the program on the computer, in memory.
private actor FakeComputer: ComputerLink {
    var files: [String: Data] = [:], moved: Set<String> = [], parts: [String: [Int: Data]] = [:]
    var piecesTaken = 0, failNext = 0, dieAfterPieces: Int?, isFull = false, folder = true, damageOnce = false, isSlow = false
    static let piece = 1000
    struct Down: Error {}

    func set(_ f: @Sendable (isolated FakeComputer) -> Void) { f(self) }

    func ask(_ operation: String, _ query: [(String, String)], _ body: Data) async throws -> Data {
        if failNext > 0 { failNext -= 1; throw Down() }
        if let d = dieAfterPieces, piecesTaken >= d { throw Down() }
        let j = operation == "piece" ? [:] : try JSONSerialization.jsonObject(with: body) as! [String: Any]
        var out: [String: Any] = [:]
        switch operation {
        case "hello": out = ["folder": folder, "piece": Self.piece, "name": "PC", "free": 1]
        case "check":
            var s: [String: String] = [:]
            for id in j["ids"] as! [String] { if moved.contains(id) { s[id] = "moved" } else if files[id] != nil { s[id] = "here" } }
            out = ["states": s]
        case "begin":
            let id = j["id"] as! String
            out = isFull ? ["error": "full"] : ["state": files[id] == nil ? "" : "here", "have": (parts[id] ?? [:]).keys.sorted()]
        case "piece":
            piecesTaken += 1
            parts[query[0].1, default: [:]][Int(query[1].1)!] = body
            out = ["ok": true]
        case "finish":
            let id = j["id"] as! String
            var d = (parts[id] ?? [:]).sorted { $0.key < $1.key }.reduce(Data()) { $0 + $1.value }
            if damageOnce { damageOnce = false; d.append(1) }
            if isSlow { isSlow = false; out = ["state": "checking"]; break }
            parts[id] = nil
            if ContentDigest.hex(of: d) == j["sha256"] as! String, d.count == j["bytes"] as! Int { files[id] = d; out = ["state": "here"] } else { out = ["error": "restart"] }
        default: break
        }
        return try JSONSerialization.data(withJSONObject: out)
    }
}

private actor FakeVideos: AutoBackupSource {
    var data: [String: [Data]], sent: Set<String> = [], broken: Set<String> = [], room = true, dates: [String: Date] = [:]
    init(_ d: [String: [Data]]) { data = d }
    func set(_ f: @Sendable (isolated FakeVideos) -> Void) { f(self) }
    func videos() -> [BackupItem] { data.map { BackupItem(id: $0.key, kind: .video, date: dates[$0.key] ?? .distantPast, bytes: Int64($0.value.reduce(0) { $0 + $1.count }), duration: 1, wasSent: false) } }
    func files(of id: String) -> [AutoBackupFile] { data[id]!.indices.map { AutoBackupFile(name: "\(id)_\($0).mov", index: $0, version: "v\($0)") } }
    func hasRoom(for item: BackupItem) -> Bool { room }
    func markSent(_ ids: [String]) { sent.formUnion(ids) }
    private func bytes(_ id: String, _ i: Int) throws -> Data { if broken.contains(id) { throw CocoaError(.fileReadUnknown) }; return data[id]![i] }
    nonisolated func read(_ file: AutoBackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws {
        var d = try await bytes(id, file.index)
        while !d.isEmpty { try await body(Data(d.prefix(333))); d = Data(d.dropFirst(333)) }
    }
}

final class AutoBackupTests: XCTestCase {
    private func noise(_ n: Int, _ seed: UInt8) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: ($0 &* 31) ^ ($0 >> 5)) &+ seed }) }
    private func run(_ s: FakeVideos, _ c: FakeComputer, look: Bool = false, report: @escaping @Sendable (AutoBackupProgress) -> Void = { _ in }) async throws -> AutoBackupResult {
        var b = AutoBackup(source: s, link: c, report: report)
        b.pause = .milliseconds(1)
        return try await b.run(device: "Test", onlyLook: look)
    }

    func testSendsWhatIsMissingAndOnlyThat() async throws {
        let s = FakeVideos(["a": [noise(3500, 1)], "b": [noise(1000, 2), noise(10, 3)]]), c = FakeComputer()
        let look = try await run(s, c, look: true)
        XCTAssertEqual(look.waiting, 2)
        XCTAssertTrue(look.confirmed.isEmpty)
        let last = LockedProgress()
        let r = try await run(s, c) { last.value = $0 }
        XCTAssertEqual(r.sent, 2); XCTAssertEqual(r.confirmed, ["a", "b"]); XCTAssertNil(r.stop); XCTAssertEqual(r.waiting, 0)
        XCTAssertEqual(last.value.videosDone, 2); XCTAssertEqual(last.value.bytesDone, 4510)
        let files = await c.files
        XCTAssertEqual(Set(files.values), [noise(3500, 1), noise(1000, 2), noise(10, 3)])
        let before = await c.piecesTaken
        let again = try await run(s, c)
        XCTAssertEqual(again.sent, 0); XCTAssertEqual(again.confirmed.count, 2)
        let after = await c.piecesTaken, sent = await s.sent
        XCTAssertEqual(before, after); XCTAssertEqual(sent, ["a", "b"])
    }

    func testGoesOnWhereItWasCutOff() async throws {
        let s = FakeVideos(["a": [noise(9500, 1)]]), c = FakeComputer()
        await c.set { $0.dieAfterPieces = 4 }
        let first = try await run(s, c)
        XCTAssertEqual(first.stop, .lost); XCTAssertTrue(first.confirmed.isEmpty)
        let marked = await s.sent
        XCTAssertTrue(marked.isEmpty)
        await c.set { $0.dieAfterPieces = nil }
        let second = try await run(s, c)
        XCTAssertEqual(second.confirmed, ["a"])
        let taken = await c.piecesTaken
        XCTAssertLessThanOrEqual(taken, 11, "sent pieces twice")
    }

    func testShortDropsAreRetried() async throws {
        let s = FakeVideos(["a": [noise(2500, 1)]]), c = FakeComputer()
        await c.set { $0.failNext = 3 }
        let r = try await run(s, c)
        XCTAssertEqual(r.sent, 1)
    }

    func testDamageIsNoticedAndSentAgain() async throws {
        let s = FakeVideos(["a": [noise(2500, 1)]]), c = FakeComputer()
        await c.set { $0.damageOnce = true; $0.isSlow = true }
        let r = try await run(s, c)
        XCTAssertEqual(r.confirmed, ["a"])
        let f = await c.files
        XCTAssertEqual(Array(f.values), [noise(2500, 1)])
    }

    func testStopsWithAReason() async throws {
        let s = FakeVideos(["a": [noise(2500, 1)]]), c = FakeComputer()
        await c.set { $0.isFull = true }
        var r = try await run(s, c)
        XCTAssertEqual(r.stop, .computerFull)
        await c.set { $0.isFull = false; $0.folder = false }
        r = try await run(s, c)
        XCTAssertEqual(r.stop, .folderMissing)
        await c.set { $0.folder = true }
        await s.set { $0.room = false }
        r = try await run(s, c)
        XCTAssertEqual(r.stop, .phoneFull); XCTAssertTrue(r.confirmed.isEmpty)
        await c.set { $0.failNext = 100 }
        r = try await run(s, c)
        XCTAssertEqual(r.stop, .lost)
    }

    func testOneUnreadableVideoDoesNotStopTheOthers() async throws {
        let s = FakeVideos(["a": [noise(2500, 1)], "b": [noise(500, 2)]]), c = FakeComputer()
        await s.set { $0.broken = ["a"]; $0.dates = ["a": Date()] }
        let r = try await run(s, c)
        XCTAssertEqual(r.failed, 1); XCTAssertEqual(r.confirmed, ["b"])
    }

    func testMovedOnTheComputerIsNotCalledSafe() async throws {
        let s = FakeVideos(["a": [noise(2500, 1), noise(20, 2)]]), c = FakeComputer()
        _ = try await run(s, c)
        let id = AutoBackup.fileID("a", "v0")
        await c.set { $0.moved = [id] }
        var r = try await run(s, c)
        XCTAssertEqual(r.moved, 1); XCTAssertTrue(r.confirmed.isEmpty); XCTAssertEqual(r.sent, 0)
        // A new version of the other part arrives, and still the whole isn't there.
        await c.set { $0.files[AutoBackup.fileID("a", "v1")] = nil }
        r = try await run(s, c)
        XCTAssertEqual(r.sent, 1); XCTAssertTrue(r.confirmed.isEmpty)
    }

    func testCancelling() async throws {
        let s = FakeVideos(["a": [noise(900_000, 1)]]), c = FakeComputer()
        let t = Task { try await run(s, c) }
        while await c.piecesTaken < 3 { await Task.yield() }
        t.cancel()
        let r = try await t.value
        XCTAssertEqual(r.stop, .interrupted); XCTAssertTrue(r.confirmed.isEmpty)
    }

    func testPairingLink() throws {
        let key = Data(0..<32).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        func link(_ a: String, _ port: String = "47800", _ k: String? = nil) -> PairedComputer? { PairedComputer(link: URL(string: "photowise://pair?a=\(a)&i=0123456789abcdef&k=\(k ?? key)&n=SHEHAN-PC&p=\(port)&v=1")!) }
        let c = try XCTUnwrap(link("192.168.1.20%2C10.0.0.4"))
        XCTAssertEqual(c.key, Data(0..<32)); XCTAssertEqual(c.addresses, ["192.168.1.20", "10.0.0.4"])
        XCTAssertEqual(c.candidates, ["192.168.1.20", "10.0.0.4", "SHEHAN-PC.local"])
        XCTAssertNil(link("8.8.8.8"), "an address on the internet")
        XCTAssertNil(link("evil.example"))
        XCTAssertNil(link("10.0.0.1", "80"))
        XCTAssertNil(link("10.0.0.1", "47800", "c2hvcnQ"))
        XCTAssertNil(PairedComputer(link: URL(string: "https://pair?v=1")!))
        XCTAssertEqual(PairedComputer.neighbours(of: "192.168.1.20").count, 253)
        XCTAssertFalse(PairedComputer.neighbours(of: "192.168.1.20").contains("192.168.1.20"))
    }

    func testListAloneFindsNewVideos() async throws {
        let index = try PhotoIndex.inMemory()
        let library = OneVideo(), engine = ScanEngine(library: library, analyzer: NoAnalysis(), index: index)
        let didList = try await engine.updateList()
        XCTAssertTrue(didList)
        let items = try await index.backupItems(.largeVideos)
        XCTAssertEqual(items.map(\.id), ["v"])
    }
}

private final class LockedProgress: @unchecked Sendable {
    private let lock = NSLock(); private var p = AutoBackupProgress()
    var value: AutoBackupProgress { get { lock.withLock { p } } set { lock.withLock { p = newValue } } }
}

private struct OneVideo: AssetLibrary {
    let v = PhotoAssetRecord(id: "v", kind: .video, creationDate: Date(), pixelWidth: 1920, pixelHeight: 1080, duration: 60, fileSize: 200_000_000, isFileSizeExact: true)
    func access() async -> LibraryAccess { .full }
    func enumerate(batchSize: Int, _ body: @Sendable ([PhotoAssetRecord]) async throws -> Void) async throws { try await body([v]) }
    func details(for assets: [PhotoAssetRecord]) async throws -> [PhotoAssetRecord] { assets }
    func existing(_ ids: [String]) async -> [String: PhotoAssetRecord] { [:] }
    func delete(_ ids: [String]) async throws {}
}
private struct NoAnalysis: AssetAnalyzer {
    func analyze(_ asset: PhotoAssetRecord, classify: Bool) async throws -> (record: ImageAnalysisRecord, isCloudOnly: Bool?) { throw CocoaError(.featureUnsupported) }
    func contentHash(of asset: PhotoAssetRecord) async throws -> String? { nil }
}
