import Foundation
import Network
import Observation
import PhotoWiseCore
import UIKit

/// Opens the backup page on the local network while its screen is showing, and closes it afterwards.
@MainActor @Observable
final class BackupService {
    private(set) var address: String?
    private(set) var code = ""
    private(set) var progress = BackupProgress()
    private(set) var problem: String?
    private(set) var sentIDs: Set<String> = []

    @ObservationIgnored private var server: BackupServer?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var port: NWEndpoint.Port = 8080
    @ObservationIgnored private var backgroundID = UIBackgroundTaskIdentifier.invalid

    func start(index: PhotoIndex, language: String) async {
        guard server == nil else { return }
        let source = CountingSource(base: PhotoKitBackupSource(index: index)) { ids in Task { @MainActor [weak self] in self?.sentIDs.formUnion(ids) } }
        #if DEBUG
        let fixed = ProcessInfo.processInfo.arguments.contains("-backupCodeForTesting") ? "123456" : nil
        #else
        let fixed: String? = nil
        #endif
        let s = BackupServer(source: source, language: language, code: fixed) { p in Task { @MainActor [weak self] in self?.progress = p } }
        server = s
        code = await s.code
        UIApplication.shared.isIdleTimerDisabled = true
        listen(s)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        if let server { Task { await server.close() } }
        server = nil
        address = nil
        progress = BackupProgress()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackground()
    }

    /// iOS lets the app finish for a short while, then suspends it and the connection with it.
    func enteredBackground() {
        guard server != nil, progress.isSending, backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Copy to computer") { [weak self] in Task { @MainActor in self?.endBackground() } }
    }

    /// Same code and address as before, so the page on the computer can go on.
    func becameActive() {
        endBackground()
        guard let server else { return }
        address = Self.localAddress().map { "http://\($0):\(port)" }
        listener?.cancel()
        listen(server)
    }

    private func endBackground() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }

    private func listen(_ server: BackupServer, on wanted: NWEndpoint.Port? = nil) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Never over the mobile network, where strangers could knock.
        parameters.prohibitedInterfaceTypes = [.cellular]
        do {
            let l = try NWListener(using: parameters, on: wanted ?? port)
            l.newConnectionHandler = { c in
                let stream = NetworkStream(c)
                Task.detached(priority: .userInitiated) { await server.serve(stream); stream.close() }
            }
            l.stateUpdateHandler = { [weak self, weak l] state in
                Task { @MainActor in
                    guard let self, let l, self.listener === l else { return }
                    switch state {
                    case .ready:
                        if let p = l.port { self.port = p }
                        self.problem = nil
                        self.address = Self.localAddress().map { "http://\($0):\(self.port)" }
                    case .failed(let error):
                        Log.app.error("Backup listener failed: \(String(describing: error), privacy: .public)")
                        if wanted == nil { self.listen(server, on: .any) } else { self.problem = tr("PhotoWise couldn’t open a connection. Leave this screen and open it again.") }
                    default: break
                    }
                }
            }
            listener = l
            l.start(queue: .global(qos: .userInitiated))
        } catch {
            if wanted == nil { listen(server, on: .any) } else { problem = tr("PhotoWise couldn’t open a connection. Leave this screen and open it again.") }
        }
    }

    /// The phone's address on Wi-Fi, or on its own hotspot.
    static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: [String: String] = [:]
        var next = list
        while let i = next {
            defer { next = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 { found[String(cString: i.pointee.ifa_name)] = String(cString: name) }
        }
        #if targetEnvironment(simulator)
        return "127.0.0.1"
        #else
        return found["en0"] ?? found.first { $0.key.hasPrefix("bridge") }?.value ?? found.first { $0.key.hasPrefix("en") && !$0.value.hasPrefix("169.254") }?.value
        #endif
    }
}

/// Passes everything on, and notes what was sent so the screen can offer it afterwards.
private struct CountingSource: BackupSource {
    let base: PhotoKitBackupSource
    let onSent: @Sendable ([String]) -> Void
    func totals() async throws -> [BackupShelf: (count: Int, bytes: Int64)] { try await base.totals() }
    func items(_ shelf: BackupShelf) async throws -> [BackupItem] { try await base.items(shelf) }
    func items(ids: [String]) async throws -> [BackupItem] { try await base.items(ids: ids) }
    func files(of id: String) async throws -> [BackupFile] { try await base.files(of: id) }
    func read(_ file: BackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws { try await base.read(file, of: id, body) }
    func thumbnail(of id: String) async -> Data? { await base.thumbnail(of: id) }
    func markSent(_ ids: [String]) async throws { try await base.markSent(ids); onSent(ids) }
}

private final class NetworkStream: ByteStream, @unchecked Sendable {
    private let connection: NWConnection
    init(_ c: NWConnection) {
        connection = c
        c.start(queue: DispatchQueue(label: "photowise.backup.connection", qos: .userInitiated))
    }

    func read() async throws -> Data? {
        try await withCheckedThrowingContinuation { c in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                if let data, !data.isEmpty { c.resume(returning: data) } else if let error { c.resume(throwing: error) } else { c.resume(returning: nil); _ = isComplete }
            }
        }
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { e in if let e { c.resume(throwing: e) } else { c.resume() } })
        }
    }

    /// Everything written so far still goes out.
    func close() {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { connection.cancel() }
        })
    }
}
