import Foundation
import XCTest
@testable import PhotoWiseCore
#if canImport(Glibc)
import Glibc
#endif

/// Files made from a seed, so every byte that arrives can be checked.
final class MadeUpSource: BackupSource, @unchecked Sendable {
    struct Entry { var item: BackupItem, names: [String], sizes: [Int], fails = false, failsAfter: Int? = nil }
    private let lock = NSLock()
    private var entries: [Entry]
    private(set) var sent: [String] = []
    init(_ e: [Entry]) { entries = e }

    static func bytes(_ seed: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 31 &+ seed &* 7) ^ ($0 >> 8)) }) }
    func seed(_ id: String, _ i: Int) -> Int { id.unicodeScalars.reduce(i) { $0 &* 33 &+ Int($1.value) } & 0xFFFF }
    static func standard() -> MadeUpSource {
        func e(_ id: String, _ kind: MediaKind, _ names: [String], _ sizes: [Int], _ claimed: Int64? = nil, day: Double = 1_650_000_000, fails: Bool = false, after: Int? = nil) -> Entry {
            Entry(item: BackupItem(id: id, kind: kind, date: Date(timeIntervalSince1970: day), bytes: claimed ?? Int64(sizes.reduce(0, +)), duration: kind == .video ? 65 : 0, wasSent: false), names: names, sizes: sizes, fails: fails, failsAfter: after)
        }
        return MadeUpSource([
            e("A/1", .image, ["IMG_0001.HEIC", "IMG_0001.MOV"], [40_000, 90_000]), e("B/1", .image, ["img_0001.heic"], [30_000]),
            e("C/1", .video, ["අවුරුදු:2022.MOV"], [2_000_000]), e("D/1", .video, ["BIG.MOV"], [3_000_000], 2_000_000_000, day: 1_700_000_000),
            e("E/1", .image, ["CLOUD.HEIC"], [10], fails: true),
        ])
    }
    private func all() -> [Entry] { lock.lock(); defer { lock.unlock() }; return entries }
    func totals() async throws -> [BackupShelf: (count: Int, bytes: Int64)] {
        var out: [BackupShelf: (count: Int, bytes: Int64)] = [:]
        for s in BackupShelf.allCases { let i = try await items(s); out[s] = (i.count, i.reduce(0) { $0 + $1.bytes }) }
        return out
    }
    func items(_ shelf: BackupShelf) async throws -> [BackupItem] {
        all().map(\.item).filter { i in
            switch shelf {
            case .everything: return true
            case .videos: return i.kind == .video
            case .largeVideos: return i.kind == .video && i.bytes >= BackupShelf.largeVideoBytes
            case .photos: return i.kind == .image
            default: return false
            }
        }
    }
    func items(ids: [String]) async throws -> [BackupItem] { ids.compactMap { id in all().first { $0.item.id == id }?.item } }
    func files(of id: String) async throws -> [BackupFile] { all().first { $0.item.id == id }!.names.enumerated().map { BackupFile(name: $1, index: $0) } }
    func read(_ file: BackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws {
        let e = all().first { $0.item.id == id }!
        if e.fails { throw CocoaError(.fileReadUnknown) }
        let d = Self.bytes(seed(id, file.index), e.sizes[file.index])
        var i = 0
        while i < d.count {
            if let stop = e.failsAfter, i >= stop { throw CocoaError(.fileReadUnknown) }
            let n = min(65_536, d.count - i)
            try await body(d.subdata(in: i..<(i + n)))
            i += n
        }
    }
    func thumbnail(of id: String) async -> Data? { nil }
    private func note(_ ids: [String]) { lock.lock(); defer { lock.unlock() }; sent += ids; for i in entries.indices where ids.contains(entries[i].item.id) { entries[i].item.wasSent = true } }
    func markSent(_ ids: [String]) async throws { note(ids) }
}

private actor Pipe: ByteStream {
    var input: [Data], output = Data()
    init(_ s: String) { input = [Data(s.utf8)] }
    func read() async throws -> Data? { input.isEmpty ? nil : input.removeFirst() }
    func write(_ data: Data) async throws { output.append(data) }
}

final class BackupTests: XCTestCase {
    private func ask(_ server: BackupServer, _ method: String, _ path: String, body: String = "", cookie: String? = nil, host: String = "192.168.1.5:8080", type: String = "application/json") async -> (status: Int, head: String, body: Data) {
        let p = Pipe("\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\nContent-Type: \(type)\r\n" + (cookie.map { "Cookie: photowise=\($0)\r\n" } ?? "") + "Content-Length: \(body.utf8.count)\r\n\r\n\(body)")
        await server.serve(p)
        let out = await p.output, split = out.range(of: Data("\r\n\r\n".utf8))!
        let head = String(decoding: out[..<split.lowerBound], as: UTF8.self)
        var payload = Data(out[split.upperBound...])
        if head.contains("Transfer-Encoding: chunked") { payload = Self.unchunk(payload) ?? Data() }
        return (Int(head.split(separator: " ")[1])!, head, payload)
    }

    /// Nil unless the closing chunk arrived, which is how a browser tells a whole download from a broken one.
    private static func unchunk(_ d: Data) -> Data? {
        var out = Data(), i = d.startIndex
        while let end = d[i...].range(of: Data("\r\n".utf8)) {
            guard let n = Int(String(decoding: d[i..<end.lowerBound], as: UTF8.self), radix: 16) else { return nil }
            if n == 0 { return out }
            guard end.upperBound + n + 2 <= d.endIndex else { return nil }
            out.append(d[end.upperBound..<(end.upperBound + n)])
            i = end.upperBound + n + 2
        }
        return nil
    }

    private func login(_ s: BackupServer) async throws -> String {
        let r = await ask(s, "POST", "/api/login", body: await s.code)
        XCTAssertEqual(r.status, 200)
        let c = try XCTUnwrap(r.head.range(of: "photowise=")).upperBound
        return String(r.head[c...].prefix { $0 != ";" })
    }

    func testCRCOfKnownText() {
        var c = CRC32()
        c.update(Data("1234".utf8)); c.update(Data("56789".utf8))
        XCTAssertEqual(c.value, 0xCBF4_3926)
    }

    func testRequestsArriveInPiecesAndBadOnesAreRefused() throws {
        var b = Data("POST /a?x=1%20 HTTP/1.1\r\nHost: 1.2.3.4\r\nContent-Length: 4\r\n\r\nab".utf8)
        XCTAssertNil(try HTTPRequest.take(from: &b))
        b.append(Data("cdGET / HTTP/1.1\r\n\r\n".utf8))
        let r = try XCTUnwrap(try HTTPRequest.take(from: &b))
        XCTAssertEqual(r.query["x"], "1 "); XCTAssertEqual(r.body, Data("abcd".utf8))
        XCTAssertEqual(try HTTPRequest.take(from: &b)?.path, "/")
        for bad in ["nonsense\r\n\r\n", "GET / HTTP/1.1\r\nContent-Length: -5\r\n\r\n", "GET http://x/ HTTP/1.1\r\n\r\n", "GET / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"] {
            var d = Data(bad.utf8)
            XCTAssertThrowsError(try HTTPRequest.take(from: &d), bad)
        }
        var huge = Data(repeating: 65, count: 20_000)
        XCTAssertThrowsError(try HTTPRequest.take(from: &huge))
    }

    func testNothingIsServedWithoutTheCode() async throws {
        let s = BackupServer(source: MadeUpSource.standard())
        for path in ["/api/shelves", "/api/items?shelf=all", "/api/thumb?id=A/1", "/api/job", "/get/1/0"] {
            let r = await ask(s, "GET", path)
            XCTAssertEqual(r.status, 401, path)
            let guessed = await ask(s, "GET", path, cookie: "made-up")
            XCTAssertEqual(guessed.status, 401, path)
        }
        let page = await ask(s, "GET", "/")
        XCTAssertEqual(page.status, 200)
        let wrong = await s.code == "111111" ? "222222" : "111111"
        for _ in 0..<5 { let r = await ask(s, "POST", "/api/login", body: wrong); XCTAssertEqual(r.status, 403) }
        let locked = await ask(s, "POST", "/api/login", body: await s.code)
        XCTAssertEqual(locked.status, 429, "guessing must be slowed down")
    }

    func testOtherWebSitesCannotReachThePhone() async throws {
        let s = BackupServer(source: MadeUpSource.standard()), c = try await login(s)
        let renamed = await ask(s, "GET", "/api/shelves", cookie: c, host: "evil.example:8080")
        XCTAssertEqual(renamed.status, 403)
        let form = await ask(s, "POST", "/api/job", body: #"{"ids":["A/1"]}"#, cookie: c, type: "text/plain")
        XCTAssertEqual(form.status, 400)
        await s.close()
        let after = await ask(s, "GET", "/api/shelves", cookie: c)
        XCTAssertEqual(after.status, 403, "leaving the screen ends every session")
    }

    func testArchiveHoldsEveryByteAndLeavesOutWhatCannotBeRead() async throws {
        let source = MadeUpSource.standard(), s = BackupServer(source: source), c = try await login(s)
        let started = await ask(s, "POST", "/api/job", body: #"{"ids":["A/1","B/1","C/1","D/1","E/1","A/1"]}"#, cookie: c)
        XCTAssertEqual(started.status, 200)
        let zip = await ask(s, "GET", "/get/1/1", cookie: c)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try zip.body.write(to: folder.appendingPathComponent("a.zip"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", "-c", "import zipfile,sys;z=zipfile.ZipFile(sys.argv[1]);assert z.testzip() is None;z.extractall(sys.argv[2]);print('\\n'.join(sorted(z.namelist())))", folder.appendingPathComponent("a.zip").path, folder.path]
        let out = Pipe_()
        p.standardOutput = out
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        let names = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        XCTAssertEqual(names.count, 5, "\(names)")
        XCTAssertTrue(names.contains("NOT COPIED.txt"))
        XCTAssertTrue(names.contains("2022-04/img_0001 (2).heic"), "two files must not overwrite each other on Windows: \(names)")
        XCTAssertTrue(names.contains("2022-04/අවුරුදු_2022.MOV"), "\(names)")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("2022-04/IMG_0001.MOV")), MadeUpSource.bytes(source.seed("A/1", 1), 90_000))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("2022-04/අවුරුදු_2022.MOV")), MadeUpSource.bytes(source.seed("C/1", 0), 2_000_000))
        XCTAssertEqual(source.sent, ["A/1", "B/1", "C/1"], "only what was sent counts as copied")

        // The 2 GB video goes on its own, as a plain file.
        let video = await ask(s, "GET", "/get/1/0", cookie: c)
        XCTAssertTrue(video.head.contains("BIG.MOV"))
        XCTAssertEqual(video.body, MadeUpSource.bytes(source.seed("D/1", 0), 3_000_000))
    }

    func testABrokenReadNeverLooksLikeAWholeDownload() async throws {
        let e = MadeUpSource.Entry(item: BackupItem(id: "X/1", kind: .video, date: nil, bytes: 500_000, duration: 5, wasSent: false), names: ["X.MOV"], sizes: [500_000], failsAfter: 200_000)
        let source = MadeUpSource([e]), s = BackupServer(source: source), c = try await login(s)
        _ = await ask(s, "POST", "/api/job", body: #"{"ids":["X/1"]}"#, cookie: c)
        let r = await ask(s, "GET", "/get/1/0", cookie: c)
        XCTAssertTrue(r.body.isEmpty, "the closing chunk must be missing")
        XCTAssertTrue(source.sent.isEmpty)
        let state = await ask(s, "GET", "/api/job", cookie: c)
        XCTAssertTrue(String(decoding: state.body, as: UTF8.self).contains("failed"))
    }

    func testPartsStaySmall() {
        let items = (0..<100).map { BackupItem(id: "\($0)", kind: $0 % 10 == 0 ? .video : .image, date: nil, bytes: $0 % 10 == 0 ? 1_000_000_000 : 40_000_000, duration: 0, wasSent: false) }
        let large = Dictionary(uniqueKeysWithValues: items.filter(BackupServer.goesAlone).map { ($0.id, [BackupFile(name: "a.mov", index: 0)]) })
        let parts = BackupServer.split(items, large)
        XCTAssertEqual(parts.flatMap(\.ids).sorted(), items.map(\.id).sorted())
        XCTAssertTrue(parts.allSatisfy { $0.isPlainFile || $0.bytes <= BackupServer.partBytes })
        XCTAssertEqual(parts.filter(\.isPlainFile).count, 10)
    }

    func testAnEditedLargeVideoCountsOnlyWhenBothFilesAreSent() async throws {
        let e = MadeUpSource.Entry(item: BackupItem(id: "V/1", kind: .video, date: nil, bytes: 3_000_000_000, duration: 5, wasSent: false), names: ["V.MOV", "V_edited.MOV"], sizes: [1_000, 2_000])
        let source = MadeUpSource([e]), s = BackupServer(source: source), c = try await login(s)
        _ = await ask(s, "POST", "/api/job", body: #"{"ids":["V/1"]}"#, cookie: c)
        let first = await ask(s, "GET", "/get/1/0", cookie: c)
        XCTAssertEqual(first.body.count, 1_000); XCTAssertTrue(source.sent.isEmpty)
        let second = await ask(s, "GET", "/get/1/1", cookie: c)
        XCTAssertEqual(second.body.count, 2_000); XCTAssertEqual(source.sent, ["V/1"])
    }

    func testIndexRemembersWhatWasSentUntilItIsEdited() async throws {
        let index = try PhotoIndex.inMemory(), old = Date(timeIntervalSince1970: 1_600_000_000)
        func asset(_ id: String, _ kind: MediaKind, _ size: Int64, modified: Date, hidden: Bool = false) -> PhotoAssetRecord {
            PhotoAssetRecord(id: id, kind: kind, creationDate: old, modificationDate: modified, pixelWidth: 100, pixelHeight: 100, fileSize: size, isFileSizeExact: true, isHidden: hidden)
        }
        try await index.storePending([asset("a", .video, 200_000_000, modified: old), asset("b", .video, 5, modified: old), asset("c", .image, 7, modified: old), asset("h", .video, 300_000_000, modified: old, hidden: true)], pass: 1)
        try await index.setDecision(.selectedForDeletion, for: ["c"])
        let t = try await index.backupTotals()
        XCTAssertEqual(t[.largeVideos]?.count, 1); XCTAssertEqual(t[.videos]?.count, 2); XCTAssertEqual(t[.everything]?.count, 3, "hidden items stay out"); XCTAssertEqual(t[.marked]?.bytes, 7)
        try await index.markSent(["a", "b"])
        let sent = try await index.sentIDs()
        XCTAssertEqual(sent, ["a", "b"])
        try await index.storePending([asset("a", .video, 200_000_000, modified: Date())], pass: 2)
        let after = try await index.backupItems(.videos).filter(\.wasSent).map(\.id)
        XCTAssertEqual(after, ["b"], "an edited video has not been copied yet")
    }

    func testNamesAreSafeOnWindows() {
        XCTAssertEqual(BackupServer.safeName("../a:b?.mov"), "_a_b_.mov")
        XCTAssertEqual(BackupServer.safeName(". "), "file")
    }

    #if canImport(Glibc)
    /// Serves the page for a real browser. Only when PHOTOWISE_DEMO holds a port.
    func testDemo() async throws {
        guard let port = ProcessInfo.processInfo.environment["PHOTOWISE_DEMO"].flatMap(UInt16.init) else { throw XCTSkip("demo only") }
        let s = BackupServer(source: MadeUpSource.standard(), language: ProcessInfo.processInfo.environment["PHOTOWISE_LANG"] ?? "en", code: "123456")
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, 4)
        var a = sockaddr_in()
        a.sin_family = UInt16(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = INADDR_ANY
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(fd, 64)
        while true {
            let c = await Self.off { accept(fd, nil, nil) }
            if c < 0 { continue }
            Task.detached { await s.serve(Socket(fd: c)); Glibc.close(c) }
        }
    }
    static func off<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T { await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: body()) } } }
    private struct Socket: ByteStream {
        let fd: Int32
        func read() async throws -> Data? {
            let fd = self.fd
            return await BackupTests.off { var b = [UInt8](repeating: 0, count: 65_536); let n = recv(fd, &b, b.count, 0); return n > 0 ? Data(b[..<n]) : nil }
        }
        func write(_ data: Data) async throws {
            let fd = self.fd
            let ok = await BackupTests.off { data.withUnsafeBytes { p in var i = 0; while i < p.count { let n = Glibc.send(fd, p.baseAddress! + i, p.count - i, 0); if n <= 0 { return false }; i += n }; return true } }
            if !ok { throw CocoaError(.fileWriteUnknown) }
        }
    }
    #endif
}
private typealias Pipe_ = Foundation.Pipe
