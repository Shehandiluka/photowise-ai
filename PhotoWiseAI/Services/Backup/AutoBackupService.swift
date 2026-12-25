import Foundation
import Observation
import Photos
import PhotoWiseCore
import UIKit

/// Sends large videos to the paired computer whenever there is a chance: when Shortcuts says the phone joined its Wi-Fi,
/// when PhotoWise is opened, and while charging. It never deletes or marks anything.
@MainActor @Observable
final class AutoBackupService {
    enum State: Equatable { case idle, looking, sending(AutoBackupProgress) }

    /// What the last run found, kept between launches.
    struct Summary: Codable, Equatable {
        var date: Date
        var found: Bool
        var sent = 0
        var sentBytes: Int64 = 0
        var onComputer = 0
        var waiting = 0
        var failed = 0
        var moved = 0
        var stop: AutoBackupResult.Stop?
    }

    private(set) var computer: PairedComputer?
    private(set) var state = State.idle
    private(set) var last: Summary?
    /// When a Shortcuts automation started a backup for the last time.
    private(set) var lastFromShortcuts: Date?
    /// Videos the computer said are there, in this session. Only these may be offered for deletion.
    private(set) var confirmed: Set<String> = []
    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: "autoBackupOn") } }

    @ObservationIgnored private var task: Task<Summary?, Never>?
    @ObservationIgnored private var backgroundID = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.allowsCellularAccess = false
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 4
        // Straight to the computer, never through a proxy.
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    init() {
        isOn = UserDefaults.standard.object(forKey: "autoBackupOn") as? Bool ?? true
        computer = ComputerKeychain.load()
        last = UserDefaults.standard.data(forKey: "autoBackupLast").flatMap { try? JSONDecoder().decode(Summary.self, from: $0) }
        lastFromShortcuts = UserDefaults.standard.object(forKey: "autoBackupShortcut") as? Date
    }

    var isRunning: Bool { task != nil }

    // MARK: Pairing

    /// Keeps the computer only once it has answered with the right key.
    func pair(_ new: PairedComputer) async -> Bool {
        stop()
        _ = await task?.value
        var c = new
        // The first question brings up iOS' own request to use the local network, and fails until it is answered.
        for attempt in 0..<8 {
            if let address = await SealedLink.find(c, addresses: c.candidates, session: session, timeout: 4) {
                c.lastAddress = address
                guard let link = SealedLink(computer: c, address: address, session: session),
                      let hello = try? JSONEncoder().encode(["device": UIDevice.current.name]), (try? await link.ask("hello", [], hello)) != nil else { continue }
                guard ComputerKeychain.save(c) else { return false }
                computer = c
                confirmed = []
                last = nil
                UserDefaults.standard.removeObject(forKey: "autoBackupLast")
                return true
            }
            if attempt < 7 { try? await Task.sleep(for: .seconds(1.5)) }
        }
        return false
    }

    func disconnect() {
        stop()
        ComputerKeychain.remove()
        computer = nil
        confirmed = []
        last = nil
        UserDefaults.standard.removeObject(forKey: "autoBackupLast")
    }

    func stop() { task?.cancel() }

    func startedByShortcuts() {
        lastFromShortcuts = Date()
        UserDefaults.standard.set(lastFromShortcuts, forKey: "autoBackupShortcut")
    }

    // MARK: Running

    /// Runs, or joins the run that is under way. `searches` also looks for a computer that got a new address, and is meant for
    /// moments when the phone is known to be on the right Wi-Fi.
    @discardableResult
    func run(environment: AppEnvironment, policy: ProtectionPolicy, searches: Bool, onlyLook: Bool = false) async -> Summary? {
        if let task { return await task.value }
        guard let computer, !environment.isTemporary, PhotoKitLibrary.currentAccess().canRead else { return nil }
        let t = Task { await work(computer, environment, policy, searches: searches, onlyLook: onlyLook) }
        task = t
        holdOpen()
        let s = await t.value
        task = nil
        state = .idle
        letGo()
        return s
    }

    private func work(_ paired: PairedComputer, _ environment: AppEnvironment, _ policy: ProtectionPolicy, searches: Bool, onlyLook: Bool) async -> Summary? {
        state = .looking
        guard let address = await find(paired, searches: searches) else {
            guard !Task.isCancelled else { return nil }
            var s = last ?? Summary(date: Date(), found: false)
            s.found = false
            // The date stays that of the last time the computer answered.
            last = s
            return Summary(date: Date(), found: false)
        }
        if address != paired.lastAddress, computer?.id == paired.id {
            var c = paired
            c.lastAddress = address
            ComputerKeychain.save(c)
            computer = c
        }
        guard let link = SealedLink(computer: paired, address: address, session: session) else { return nil }
        // Finds videos that were filmed since the last scan.
        do { try await environment.engine.updateList(policy: policy) } catch { Log.app.notice("Backup: list not updated, \(String(describing: error), privacy: .public)") }
        let backup = AutoBackup(source: PhotoKitAutoBackupSource(base: PhotoKitBackupSource(index: environment.index)), link: link) { p in
            Task { @MainActor [weak self] in if self?.task != nil { self?.state = .sending(p) } }
        }
        do {
            let r = try await backup.run(device: UIDevice.current.name, onlyLook: onlyLook)
            confirmed = r.confirmed
            let s = Summary(date: Date(), found: true, sent: r.sent, sentBytes: r.sentBytes, onComputer: r.confirmed.count, waiting: r.waiting, failed: r.failed, moved: r.moved, stop: r.stop)
            keep(s)
            Log.app.info("Backup: \(r.sent) sent, \(r.waiting) waiting, stop \(r.stop?.rawValue ?? "none", privacy: .public)")
            return s
        } catch {
            Log.app.error("Backup: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func keep(_ s: Summary) {
        last = s
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: "autoBackupLast")
    }

    private func find(_ c: PairedComputer, searches: Bool) async -> String? {
        // Right after joining a Wi-Fi the phone may not have its own address yet.
        for attempt in 0..<(searches ? 4 : 1) {
            if Task.isCancelled { return nil }
            if let a = await SealedLink.find(c, addresses: c.candidates, session: session, timeout: 3) { return a }
            if searches, attempt == 1, let own = BackupService.localAddress(),
               let a = await SealedLink.find(c, addresses: PairedComputer.neighbours(of: own), session: session, timeout: 2) { return a }
            if searches { try? await Task.sleep(for: .seconds(1)) }
        }
        return nil
    }

    // MARK: Time in the background

    /// iOS allows about half a minute after the app is left. What didn't fit goes on next time.
    private func holdOpen() {
        guard backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Back up videos") { [weak self] in
            MainActor.assumeIsolated {
                self?.stop()
                self?.letGo()
            }
        }
    }

    private func letGo() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }
}

/// Large videos from the index, bytes from Photos.
struct PhotoKitAutoBackupSource: AutoBackupSource {
    let base: PhotoKitBackupSource

    func videos() async throws -> [BackupItem] { try await base.items(.largeVideos) }
    func markSent(_ ids: [String]) async throws { try await base.markSent(ids) }

    func files(of id: String) async throws -> [AutoBackupFile] {
        var edit: String?
        var out: [AutoBackupFile] = []
        for f in try await base.files(of: id) {
            guard f.isEdited else { out.append(AutoBackupFile(name: f.name, index: f.index, version: "original \(out.count)")); continue }
            // The recipe of the edit tells one edit from the next. Later changes, such as marking a favorite, don't count.
            if edit == nil { edit = await base.editID(of: id) }
            // Without it the video counts as not backed up, never as done.
            guard let edit else { throw CocoaError(.fileReadUnknown) }
            out.append(AutoBackupFile(name: f.name, index: f.index, version: "edit \(edit)"))
        }
        return out
    }

    func read(_ file: AutoBackupFile, of id: String, _ body: @escaping @Sendable (Data) async throws -> Void) async throws {
        try await base.read(BackupFile(name: file.name, index: file.index), of: id, body)
    }

    func hasRoom(for item: BackupItem) async -> Bool {
        guard (try? await base.index.asset(item.id))?.isCloudOnly != false else { return true }
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        // Photos may keep the download for a while.
        return free == 0 || free > item.bytes + 500_000_000
    }
}
