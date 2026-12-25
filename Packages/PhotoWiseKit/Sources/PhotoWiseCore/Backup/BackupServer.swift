import Foundation

/// What can be copied to a computer. The web page shows these as its shelves.
public enum BackupShelf: Sendable, Hashable, CaseIterable {
    case largeVideos, videos, photos, screenshots, marked, everything
    public var key: String {
        switch self {
        case .largeVideos: return "large"
        case .videos: return "videos"
        case .photos: return "photos"
        case .screenshots: return "screenshots"
        case .marked: return "marked"
        case .everything: return "all"
        }
    }
    public static let largeVideoBytes: Int64 = 100_000_000
}

public struct BackupItem: Sendable, Hashable {
    public var id: String
    public var kind: MediaKind
    public var date: Date?
    public var bytes: Int64
    public var duration: Double
    /// True when this version of the item has been sent to a computer before.
    public var wasSent: Bool
    public init(id: String, kind: MediaKind, date: Date?, bytes: Int64, duration: Double, wasSent: Bool) {
        self.id = id; self.kind = kind; self.date = date; self.bytes = bytes; self.duration = duration; self.wasSent = wasSent
    }
}

/// One file of an item. A Live Photo has two, an edited photo has the original and the edited version.
public struct BackupFile: Sendable, Hashable {
    public var name: String
    public var index: Int
    public var isEdited: Bool
    public init(name: String, index: Int, isEdited: Bool = false) { self.name = name; self.index = index; self.isEdited = isEdited }
}

public protocol BackupSource: Sendable {
    func totals() async throws -> [BackupShelf: (count: Int, bytes: Int64)]
    func items(_ shelf: BackupShelf) async throws -> [BackupItem]
    func items(ids: [String]) async throws -> [BackupItem]
    func files(of id: String) async throws -> [BackupFile]
    /// Reads one original from start to end. `body` is called in order and may take its time.
    func read(_ file: BackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws
    func thumbnail(of id: String) async -> Data?
    func markSent(_ ids: [String]) async throws
}

public struct BackupProgress: Sendable, Equatable {
    public var isConnected = false
    public var isSending = false
    public var itemsSent = 0
    public var itemsTotal = 0
    public var bytesSent: Int64 = 0
    public var bytesTotal: Int64 = 0
    public var failures = 0
    public init() {}
}

/// Serves the backup page to a browser on the same network. Everything except the page itself and the login needs
/// the six-digit code shown on the phone.
public actor BackupServer {
    /// Bigger archives are split, so that a broken connection costs one part and not everything.
    static let partBytes: Int64 = 1_500_000_000

    struct Part: Sendable {
        enum State: String, Sendable { case waiting, sending, done, failed }
        var ids: [String], bytes: Int64, state = State.waiting, sent: Int64 = 0, missing = 0
        /// A file of a large video is sent as it is, without an archive around it.
        var file: BackupFile?
        var isPlainFile: Bool { file != nil }
    }
    private struct Job { var number: Int, parts: [Part], names = Set<String>(), paths: [String: String] = [:] }

    private let source: BackupSource
    private let language: String
    private let report: @Sendable (BackupProgress) -> Void
    public private(set) var code: String
    private var sessions = Set<String>()
    private var wrongGuesses = 0
    private var lockedUntil = Date.distantPast
    private var job: Job?
    private var jobCount = 0
    private var lastReport = Date.distantPast
    private var isClosed = false

    public init(source: BackupSource, language: String = "en", code: String? = nil, report: @escaping @Sendable (BackupProgress) -> Void = { _ in }) {
        self.source = source
        self.language = language
        self.report = report
        self.code = code ?? Self.newCode()
    }

    private static func newCode() -> String { (0..<6).map { _ in String(Int.random(in: 0...9)) }.joined() }

    /// Every connection fails from here on.
    public func close() { isClosed = true; sessions = [] }

    // MARK: Connection

    public nonisolated func serve(_ stream: ByteStream) async {
        var buffer = Data()
        do {
            while true {
                while let request = try HTTPRequest.take(from: &buffer) {
                    guard try await answer(request, on: stream), !request.wantsClose else { return }
                }
                guard let more = try await stream.read() else { return }
                buffer.append(more)
            }
        } catch is HTTPRequest.Failure {
            try? await send(.text("Bad request", status: 400), on: stream)
        } catch {}
    }

    private nonisolated func send(_ r: HTTPResponse, on stream: ByteStream) async throws { try await stream.write(r.head() + r.body) }

    private nonisolated func answer(_ r: HTTPRequest, on stream: ByteStream) async throws -> Bool {
        if let (job, part) = Self.download(r), await isAllowed(r) {
            try await sendPart(job, part, on: stream)
            return false
        }
        try await send(await respond(to: r), on: stream)
        return true
    }

    private static func download(_ r: HTTPRequest) -> (Int, Int)? {
        let p = r.path.split(separator: "/")
        guard r.method == "GET", p.count == 3, p[0] == "get", let job = Int(p[1]), let part = Int(p[2]) else { return nil }
        return (job, part)
    }

    /// The Host header must be a plain address. A web site elsewhere that points its own name at this phone is refused.
    static func isAddress(_ host: String?) -> Bool {
        guard var h = host, !h.isEmpty else { return false }
        if h.hasPrefix("[") { return true }
        if let colon = h.lastIndex(of: ":") { h = String(h[..<colon]) }
        return h == "localhost" || (h.split(separator: ".", omittingEmptySubsequences: false).count == 4 && h.allSatisfy { $0.isNumber || $0 == "." })
    }

    private func isAllowed(_ r: HTTPRequest) -> Bool {
        !isClosed && Self.isAddress(r.headers["host"]) && r.cookie("photowise").map(sessions.contains) == true
    }

    // MARK: Routes

    private struct Shelf: Encodable { let key: String, count: Int, bytes: Int64 }
    private struct Row: Encodable { let id: String, video: Bool, date: Double?, bytes: Int64, seconds: Double, sent: Bool }
    private struct Order: Decodable { let ids: [String] }
    private struct PartView: Encodable { let state: String, items: Int, bytes: Int64, sent: Int64, missing: Int }
    private struct JobView: Encodable { let job: Int, parts: [PartView] }

    func respond(to r: HTTPRequest) async -> HTTPResponse {
        guard !isClosed, Self.isAddress(r.headers["host"]) else { return .text("Open the address shown on the phone.", status: 403) }
        switch (r.method, r.path) {
        case ("GET", "/"): return HTTPResponse(body: Data(BackupPage.html(language: language).utf8))
        case ("POST", "/api/login"): return login(r)
        default: break
        }
        guard isAllowed(r) else { return .text("Enter the code shown on the phone.", status: 401) }
        do {
            switch (r.method, r.path) {
            case ("GET", "/api/shelves"):
                let t = try await source.totals()
                return .json(BackupShelf.allCases.compactMap { s in t[s].map { Shelf(key: s.key, count: $0.count, bytes: $0.bytes) } })
            case ("GET", "/api/items"):
                guard let shelf = BackupShelf.allCases.first(where: { $0.key == r.query["shelf"] }) else { return .text("No such list", status: 404) }
                return .json(try await source.items(shelf).map { Row(id: $0.id, video: $0.kind == .video, date: $0.date?.timeIntervalSince1970, bytes: $0.bytes, seconds: $0.duration, sent: $0.wasSent) })
            case ("GET", "/api/thumb"):
                guard let id = r.query["id"], let d = await source.thumbnail(of: id) else { return .text("No preview", status: 404) }
                return HTTPResponse(type: "image/jpeg", body: d)
            case ("POST", "/api/job"):
                guard r.headers["content-type"]?.hasPrefix("application/json") == true, let order = try? JSONDecoder().decode(Order.self, from: r.body) else { return .text("Bad request", status: 400) }
                return try await start(order.ids)
            case ("GET", "/api/job"): return .json(view())
            default: return .text("Not found", status: 404)
            }
        } catch { return .text("The phone could not read its photo library.", status: 400) }
    }

    private func login(_ r: HTTPRequest) -> HTTPResponse {
        guard Date() >= lockedUntil else { return .text("Too many wrong codes. Wait a minute.", status: 429) }
        let given = String(decoding: r.body.prefix(32), as: UTF8.self).filter(\.isNumber)
        guard given == code else {
            wrongGuesses += 1
            // Five tries a minute against a million codes.
            if wrongGuesses % 5 == 0 { lockedUntil = Date().addingTimeInterval(60) }
            return .text("That code is not right.", status: 403)
        }
        wrongGuesses = 0
        let token = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
        sessions.insert(token)
        publish(force: true)
        return HTTPResponse(type: "application/json", headers: [("Set-Cookie", "photowise=\(token); Path=/; HttpOnly; SameSite=Strict")], body: Data("{}".utf8))
    }

    // MARK: Jobs

    private func start(_ ids: [String]) async throws -> HTTPResponse {
        if let job, job.parts.contains(where: { $0.state == .sending }) { return .text("A copy is still running.", status: 400) }
        var seen = Set<String>()
        let items = try await source.items(ids: ids.filter { seen.insert($0).inserted })
        guard !items.isEmpty else { return .text("Nothing to copy", status: 400) }
        jobCount += 1
        var large: [String: [BackupFile]] = [:]
        for i in items where Self.goesAlone(i) { large[i.id] = try await source.files(of: i.id) }
        job = Job(number: jobCount, parts: Self.split(items, large))
        publish(force: true)
        return .json(view())
    }

    static func goesAlone(_ i: BackupItem) -> Bool { i.kind == .video && i.bytes > partBytes / 2 }

    static func split(_ items: [BackupItem], _ large: [String: [BackupFile]]) -> [Part] {
        var parts: [Part] = [], ids: [String] = [], bytes: Int64 = 0
        func close() {
            if !ids.isEmpty { parts.append(Part(ids: ids, bytes: bytes)) }
            ids = []; bytes = 0
        }
        for i in items {
            if let files = large[i.id], !files.isEmpty {
                // An edited video has its original as well. The size is known for the item, not for each file.
                for f in files { parts.append(Part(ids: [i.id], bytes: i.bytes / Int64(files.count), file: f)) }
                continue
            }
            if bytes + i.bytes > partBytes || ids.count >= 5_000 { close() }
            ids.append(i.id)
            bytes += i.bytes
        }
        close()
        return parts
    }

    private func view() -> JobView? {
        job.map { JobView(job: $0.number, parts: $0.parts.map { PartView(state: $0.state.rawValue, items: $0.ids.count, bytes: $0.bytes, sent: $0.sent, missing: $0.missing) }) }
    }

    private func publish(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastReport) > 0.25 else { return }
        lastReport = Date()
        var p = BackupProgress()
        p.isConnected = !sessions.isEmpty
        for part in job?.parts ?? [] {
            p.isSending = p.isSending || part.state == .sending
            p.itemsTotal += part.ids.count
            p.itemsSent += part.state == .done ? part.ids.count - part.missing : 0
            p.bytesTotal += part.bytes
            p.bytesSent += part.sent
            p.failures += part.missing
        }
        report(p)
    }

    private func begin(_ number: Int, _ n: Int) -> Part? {
        guard !isClosed, job?.number == number, let part = job?.parts[safe: n], part.state != .sending else { return nil }
        job!.parts[n].state = .sending
        job!.parts[n].sent = 0
        job!.parts[n].missing = 0
        publish(force: true)
        return part
    }

    private func sent(_ number: Int, _ n: Int, _ bytes: Int) throws {
        guard !isClosed, job?.number == number else { throw CancellationError() }
        job!.parts[n].sent += Int64(bytes)
        publish()
    }

    private func finish(_ number: Int, _ n: Int, _ state: Part.State, missing: Int = 0) {
        guard job?.number == number else { return }
        job!.parts[n].state = state
        job!.parts[n].missing = missing
        publish(force: true)
    }

    private func isComplete(_ number: Int, _ id: String) -> Bool { job?.number == number && job!.parts.filter { $0.ids == [id] }.allSatisfy { $0.state == .done } }

    /// A name no other file in this job has, whatever the case of its letters. A second try gets the same name again.
    private func unique(_ folder: String, _ file: BackupFile, of id: String) -> String {
        let key = "\(id)|\(file.index)"
        if let known = job?.paths[key] { return known }
        let clean = Self.safeName(file.name), dot = clean.lastIndex(of: ".") ?? clean.endIndex
        var path = folder + clean, n = 2
        while job?.names.insert(path.lowercased()).inserted == false { path = folder + clean[..<dot] + " (\(n))" + clean[dot...]; n += 1 }
        job?.paths[key] = path
        return path
    }

    static func safeName(_ name: String) -> String {
        let bad = Set("/\\:*?\"<>|")
        let s = String(name.map { bad.contains($0) || $0.unicodeScalars.contains { $0.value < 32 } ? "_" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return s.isEmpty ? "file" : String(s.suffix(150))
    }

    private static func disposition(_ name: String) -> (String, String) {
        let ascii = String(name.map { $0.isASCII && $0 != "\"" ? $0 : "_" })
        let full = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file"
        return ("Content-Disposition", "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(full)")
    }

    private nonisolated func sendPart(_ number: Int, _ n: Int, on stream: ByteStream) async throws {
        guard let part = await begin(number, n) else { return try await send(.text("This part is not available.", status: 404), on: stream) }
        do {
            let missing = try await part.isPlainFile ? sendFile(part, number, n, on: stream) : sendArchive(part, number, n, on: stream)
            try await stream.write(Data("0\r\n\r\n".utf8))
            if part.file == nil { try await source.markSent(part.ids.filter { !missing.contains($0) }) }
            await finish(number, n, .done, missing: missing.count)
            // A video in several files counts only when the last of them is through.
            if part.file != nil, await isComplete(number, part.ids[0]) { try await source.markSent(part.ids) }
        } catch {
            await finish(number, n, .failed)
            throw error
        }
    }

    private nonisolated func chunk(_ data: Data, on stream: ByteStream) async throws {
        guard !data.isEmpty else { return }
        try await stream.write(Data((String(data.count, radix: 16) + "\r\n").utf8) + data + Data("\r\n".utf8))
    }

    private nonisolated func sendFile(_ part: Part, _ number: Int, _ n: Int, on stream: ByteStream) async throws -> Set<String> {
        let id = part.ids[0], file = part.file!
        let name = await unique("", file, of: id)
        try await stream.write(HTTPResponse(type: "application/octet-stream", headers: [Self.disposition(name), ("Connection", "close")]).head(isStream: true))
        try await source.read(file, of: id) { d in
            try await self.chunk(d, on: stream)
            try await self.sent(number, n, d.count)
        }
        return []
    }

    private nonisolated func sendArchive(_ part: Part, _ number: Int, _ n: Int, on stream: ByteStream) async throws -> Set<String> {
        let day = Self.folder.string(from: Date()), title = "PhotoWise \(day)-\(number)-\(n + 1).zip"
        try await stream.write(HTTPResponse(type: "application/zip", headers: [Self.disposition(title), ("Connection", "close")]).head(isStream: true))
        let zip = ZipBox()
        var missing = Set<String>()
        let items = Dictionary(try await source.items(ids: part.ids).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in part.ids {
            let date = items[id]?.date ?? Date()
            let folder = (items[id]?.date).map { Self.month.string(from: $0) + "/" } ?? "No date/"
            let files = (try? await source.files(of: id)) ?? []
            if files.isEmpty { missing.insert(id) }
            for f in files {
                let path = await unique(folder, f, of: id), started = Flag()
                do {
                    try await source.read(f, of: id) { d in
                        // The entry starts with its first bytes, so a file that can't be opened leaves no trace.
                        if started.raise() { try await self.chunk(try zip.with { try $0.begin(name: path, date: date) }, on: stream) }
                        try zip.with { try $0.add(d) }
                        try await self.chunk(d, on: stream)
                        try await self.sent(number, n, d.count)
                    }
                } catch {
                    // Half a file must never look like a whole one: break off, and the browser reports a failed download.
                    if started.isRaised || error is CancellationError || error is ZipWriter.Failure { throw error }
                    missing.insert(id)
                    continue
                }
                if started.isRaised { try await chunk(zip.with { $0.end() }, on: stream) } else { missing.insert(id) }
            }
        }
        if !missing.isEmpty {
            let note = Data("\(missing.count) of \(part.ids.count) items could not be read, often because they are in iCloud and the phone was offline. They are still on the phone.\r\n".utf8)
            try await chunk(zip.with { try $0.begin(name: "NOT COPIED.txt", date: Date()) }, on: stream)
            try zip.with { try $0.add(note) }
            try await chunk(note, on: stream)
            try await chunk(zip.with { $0.end() }, on: stream)
        }
        try await chunk(zip.with { try $0.finish() }, on: stream)
        return missing
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
    nonisolated(unsafe) private static let folder = formatter("yyyy-MM-dd"), month = formatter("yyyy-MM")
}

private final class ZipBox: @unchecked Sendable {
    private let lock = NSLock()
    private var zip = ZipWriter()
    func with<T>(_ body: (inout ZipWriter) throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body(&zip) }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    var isRaised: Bool { lock.lock(); defer { lock.unlock() }; return up }
    /// True the first time only.
    func raise() -> Bool { lock.lock(); defer { lock.unlock() }; defer { up = true }; return !up }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
