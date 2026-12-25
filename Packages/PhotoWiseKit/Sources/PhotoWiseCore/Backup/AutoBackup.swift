import Foundation

/// The computer that PhotoWise Backup runs on, as its QR code describes it.
public struct PairedComputer: Codable, Sendable, Equatable {
    public var id: String
    public var key: Data
    public var name: String
    public var addresses: [String]
    public var port: Int
    /// Where it answered last.
    public var lastAddress: String?

    public init(id: String, key: Data, name: String, addresses: [String], port: Int, lastAddress: String? = nil) {
        self.id = id; self.key = key; self.name = name; self.addresses = addresses; self.port = port; self.lastAddress = lastAddress
    }

    /// Reads `photowise://pair?…`. Anything odd is refused, since any app or web page can open such a link.
    public init?(link: URL) {
        guard link.scheme?.lowercased() == "photowise", link.host == "pair", let parts = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return nil }
        var values: [String: String] = [:]
        for q in parts.queryItems ?? [] { values[q.name] = q.value }
        var base64 = (values["k"] ?? "").replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard values["v"] == "1", let id = values["i"], id.count == 16, id.allSatisfy(\.isHexDigit),
              let key = Data(base64Encoded: base64), key.count == 32, let port = values["p"].flatMap({ Int($0) }), (1024...65535).contains(port) else { return nil }
        let addresses = (values["a"] ?? "").split(separator: ",").map(String.init)
        guard addresses.count <= 8, addresses.allSatisfy(Self.isLocal) else { return nil }
        // Go writes a space as "+", which URLComponents leaves alone.
        let name = String((values["n"] ?? "").replacingOccurrences(of: "+", with: " ").filter { !$0.isNewline }.prefix(40))
        self.init(id: id, key: key, name: name.isEmpty ? "Computer" : name, addresses: addresses, port: port)
    }

    /// Only home and office networks. Videos never go to an address on the internet.
    static func isLocal(_ address: String) -> Bool {
        let n = address.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 10 || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 192 && n[1] == 168) || (n[0] == 169 && n[1] == 254) || n[0] == 127
    }

    /// Where to look, the likeliest first. Windows and Macs answer to "name.local" when their number has changed.
    public var candidates: [String] {
        var out: [String] = []
        let host = name.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : " " }
        let local = host.contains(" ") ? [] : [String(host) + (name.hasSuffix(".local") ? "" : ".local")]
        for a in [lastAddress].compactMap({ $0 }) + addresses + local where !out.contains(a) { out.append(a) }
        return out
    }

    /// Every other address on the same small network, for when the computer has moved. Networks larger than 254 devices are looked at around our own address only.
    public static func neighbours(of address: String) -> [String] {
        let n = address.split(separator: ".")
        guard n.count == 4, isLocal(address), let own = Int(n[3]) else { return [] }
        return (1...254).filter { $0 != own }.map { "\(n[0]).\(n[1]).\(n[2]).\($0)" }
    }
}

/// Carries one sealed question to the computer and brings back its answer.
public protocol ComputerLink: Sendable {
    func ask(_ operation: String, _ query: [(String, String)], _ body: Data) async throws -> Data
}

public struct AutoBackupFile: Sendable {
    public var name: String
    public var index: Int
    /// Differs for each version of the content, so an edited video is sent once per edit.
    public var version: String
    public init(name: String, index: Int, version: String) { self.name = name; self.index = index; self.version = version }
}

public protocol AutoBackupSource: Sendable {
    func videos() async throws -> [BackupItem]
    func files(of id: String) async throws -> [AutoBackupFile]
    func read(_ file: AutoBackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws
    /// False when an original has to come from iCloud first and this phone has no room for it.
    func hasRoom(for item: BackupItem) async -> Bool
    func markSent(_ ids: [String]) async throws
}

public struct AutoBackupProgress: Sendable, Equatable {
    public var videos = 0
    public var videosDone = 0
    public var bytes: Int64 = 0
    public var bytesDone: Int64 = 0
    public init() {}
    public var fraction: Double { bytes > 0 ? min(1, Double(bytesDone) / Double(bytes)) : 0 }
}

public struct AutoBackupResult: Sendable, Equatable {
    public enum Stop: String, Sendable, Codable { case lost, computerFull, folderMissing, interrupted, phoneFull }
    /// Videos that are on the computer now, read back there and compared with what this phone sent.
    public var confirmed: Set<String> = []
    public var sent = 0
    public var sentBytes: Int64 = 0
    public var failed = 0
    /// Saved once, and since then moved or deleted on the computer.
    public var moved = 0
    public var waiting = 0
    public var stop: Stop?
    public init() {}
}

/// Sends the large videos that the computer doesn't have yet. What arrived stays there, so a run that is cut off is continued by the next one.
public struct AutoBackup: Sendable {
    private struct Hello: Decodable { var folder: Bool; var piece: Int }
    private struct States: Decodable { var states: [String: String] }
    private struct Begun: Decodable { var state: String?; var have: [Int]?; var error: String? }
    private struct Answer: Decodable { var state: String?; var error: String? }

    let source: any AutoBackupSource
    let link: any ComputerLink
    let report: @Sendable (AutoBackupProgress) -> Void
    var pause: Duration = .seconds(1)

    public init(source: any AutoBackupSource, link: any ComputerLink, report: @escaping @Sendable (AutoBackupProgress) -> Void = { _ in }) {
        self.source = source; self.link = link; self.report = report
    }

    static func fileID(_ asset: String, _ version: String) -> String { ContentDigest.hex(of: Data("\(asset)|\(version)".utf8)) }

    /// `onlyLook` finds out what is there without sending anything.
    public func run(device: String, onlyLook: Bool = false) async throws -> AutoBackupResult {
        var result = AutoBackupResult()
        let hello: Hello
        do { hello = try await ask("hello", ["device": device]) } catch { result.stop = Task.isCancelled ? .interrupted : .lost; return result }
        guard hello.piece > 0, hello.piece <= 64 << 20 else { result.stop = .lost; return result }

        var jobs: [(item: BackupItem, files: [AutoBackupFile])] = []
        do {
            // The newest first: those are the ones that exist only once.
            for item in try await source.videos().sorted(by: { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }) {
                try Task.checkCancellation()
                do {
                    let files = try await source.files(of: item.id)
                    if !files.isEmpty { jobs.append((item, files)) }
                } catch is CancellationError { throw CancellationError() } catch { result.failed += 1 }
            }
            var states: [String: String] = [:]
            let ids = jobs.flatMap { j in j.files.map { Self.fileID(j.item.id, $0.version) } }
            for chunk in ids.chunked(2000) { states.merge(try await (ask("check", ["ids": chunk]) as States).states) { $1 } }
            var missing: [(item: BackupItem, files: [AutoBackupFile])] = []
            // One part here and another part moved away is not a whole copy.
            var partlyMoved: Set<String> = []
            for job in jobs {
                let s = job.files.map { states[Self.fileID(job.item.id, $0.version)] ?? "" }
                if s.contains("moved") { result.moved += 1; partlyMoved.insert(job.item.id) }
                if s.contains("") { missing.append((job.item, zip(job.files, s).filter { $0.1.isEmpty }.map(\.0))) } else if !s.contains("moved") { result.confirmed.insert(job.item.id) }
            }
            result.waiting = missing.count
            try await source.markSent(Array(result.confirmed))
            if onlyLook { return result }
            if !missing.isEmpty, !hello.folder { result.stop = .folderMissing; return result }

            let meter = Meter(videos: missing.count, bytes: missing.reduce(0) { $0 + $1.item.bytes }, report)
            for job in missing {
                try Task.checkCancellation()
                guard await source.hasRoom(for: job.item) else { result.stop = .phoneFull; await meter.finishedVideo(job.item.bytes); continue }
                do {
                    var isWhole = true
                    for f in job.files where try await !send(f, job.item, piece: hello.piece, meter) { isWhole = false }
                    if isWhole {
                        result.sent += 1
                        result.sentBytes += job.item.bytes
                        result.waiting -= 1
                        if !partlyMoved.contains(job.item.id) { result.confirmed.insert(job.item.id); try await source.markSent([job.item.id]) }
                    } else { result.failed += 1 }
                } catch let e as Trouble {
                    result.stop = e.stop
                    return result
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // This one can't be read. The others still can.
                    result.failed += 1
                }
                await meter.finishedVideo(job.item.bytes)
            }
        } catch is CancellationError {
            result.stop = .interrupted
        } catch let e as Trouble {
            result.stop = Task.isCancelled ? .interrupted : e.stop
        }
        return result
    }

    private struct Trouble: Error { var stop: AutoBackupResult.Stop }

    private func ask<T: Decodable>(_ operation: String, _ body: some Encodable) async throws -> T {
        let data = try JSONEncoder().encode(body)
        return try JSONDecoder().decode(T.self, from: try await carry(operation, [], data))
    }

    /// Wi-Fi drops now and then, so a question is asked up to four times.
    private func carry(_ operation: String, _ query: [(String, String)], _ body: Data) async throws -> Data {
        for attempt in 1...4 {
            try Task.checkCancellation()
            do { return try await link.ask(operation, query, body) } catch {
                try Task.checkCancellation()
                if attempt == 4 { break }
                try await Task.sleep(for: pause * attempt)
            }
        }
        throw Trouble(stop: .lost)
    }

    private func trouble(_ error: String) -> Trouble? {
        switch error {
        case "full": return Trouble(stop: .computerFull)
        case "folder": return Trouble(stop: .folderMissing)
        default: return nil
        }
    }

    private struct Begin: Encodable { var id: String; var name: String; var bytes: Int64; var created: Double }
    private struct Finish: Encodable { var id: String; var bytes: Int64; var sha256: String }

    /// True once the computer says that the file on its disk is the same as the one here.
    private func send(_ file: AutoBackupFile, _ item: BackupItem, piece: Int, _ meter: Meter) async throws -> Bool {
        let id = Self.fileID(item.id, file.version)
        for attempt in 1...2 {
            let begun: Begun = try await ask("begin", Begin(id: id, name: file.name, bytes: item.bytes, created: item.date?.timeIntervalSince1970 ?? 0))
            if let t = begun.error.flatMap(trouble) { throw t }
            if begun.state == "here" { return true }
            guard begun.error == nil, begun.state != "moved" else { return false }
            let sender = PieceSender(size: piece, have: Set(begun.have ?? []), meter: meter) { n, data in
                let answer = try JSONDecoder().decode(Answer.self, from: try await carry("piece", [("f", id), ("i", String(n))], data))
                if let t = answer.error.flatMap(trouble) { throw t }
                if answer.error != nil { throw Restart() }
            }
            do {
                try await source.read(file, of: item.id) { try await sender.take($0) }
                let (bytes, sum) = try await sender.end()
                guard bytes > 0 else { return false }
                while true {
                    let a: Answer = try await ask("finish", Finish(id: id, bytes: bytes, sha256: sum))
                    if a.state == "here" { return true }
                    if let t = a.error.flatMap(trouble) { throw t }
                    if a.state != "checking" { throw Restart() }
                    // A big file takes a while to read back. The meter moves, so iOS sees that work goes on.
                    await meter.nudge()
                    try await Task.sleep(for: pause)
                }
            } catch is Restart {
                await sender.cancel()
                if attempt == 2 { return false }
            } catch {
                await sender.cancel()
                throw error
            }
        }
        return false
    }

    private struct Restart: Error {}

    /// Cuts a stream into pieces and keeps two on their way, so at most three are ever in memory.
    private actor PieceSender {
        private let size: Int, have: Set<Int>, meter: Meter
        private let send: @Sendable (Int, Data) async throws -> Void
        private var buffer = Data(), number = 0, total: Int64 = 0, digest = ContentDigest()
        private var running: [Task<Void, Error>] = []

        init(size: Int, have: Set<Int>, meter: Meter, send: @escaping @Sendable (Int, Data) async throws -> Void) {
            self.size = size; self.have = have; self.meter = meter; self.send = send
        }

        func take(_ data: Data) async throws {
            try Task.checkCancellation()
            digest.update(data)
            total += Int64(data.count)
            buffer.append(data)
            while buffer.count >= size {
                let piece = Data(buffer.prefix(size))
                buffer = Data(buffer.dropFirst(size))
                try await pass(piece)
            }
        }

        private func pass(_ piece: Data) async throws {
            let n = number
            number += 1
            if have.contains(n) { await meter.add(piece.count); return }
            if running.count >= 2 { try await running.removeFirst().value }
            running.append(Task { [send, meter] in try await send(n, piece); await meter.add(piece.count) })
        }

        func end() async throws -> (Int64, String) {
            if !buffer.isEmpty { try await pass(buffer); buffer = Data() }
            while !running.isEmpty { try await running.removeFirst().value }
            return (total, digest.finalize())
        }

        func cancel() { running.forEach { $0.cancel() }; running = [] }
    }

    private actor Meter {
        private var p = AutoBackupProgress(), ofVideo: Int64 = 0, base: Int64 = 0
        private let report: @Sendable (AutoBackupProgress) -> Void
        init(videos: Int, bytes: Int64, _ report: @escaping @Sendable (AutoBackupProgress) -> Void) {
            p.videos = videos; p.bytes = bytes; self.report = report
            report(p)
        }
        func add(_ n: Int) { ofVideo += Int64(n); p.bytesDone = base + ofVideo; report(p) }
        func nudge() { report(p) }
        func finishedVideo(_ bytes: Int64) { base += bytes; ofVideo = 0; p.bytesDone = base; p.videosDone += 1; report(p) }
    }
}
