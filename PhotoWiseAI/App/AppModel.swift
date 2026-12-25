import Foundation
import Observation
import Photos
import PhotoWiseCore
import PhotoWiseMedia
import UIKit

/// App-wide state: access, scanning, the dashboard numbers and the deletion selection.
@MainActor @Observable
final class AppModel {
    let settings: AppSettings
    @ObservationIgnored private(set) var environment: AppEnvironment
    var index: PhotoIndex { environment.index }

    let autoBackup = AutoBackupService()

    private(set) var access: LibraryAccess = .notDetermined
    /// False until saved results have been read, so no screen claims there are none.
    private(set) var hasLoaded = false
    private(set) var stats = LibraryStats()
    private(set) var years: [YearTotal] = []
    private(set) var groupTotals: [GroupTotal] = []
    private(set) var screenRecordings: (count: Int, bytes: Int64) = (0, 0)
    private(set) var blurryBytes: Int64 = 0
    private(set) var categories: [PhotoCategory: (count: Int, bytes: Int64)] = [:]
    private(set) var lastSession: ScanSession?

    private(set) var progress: ScanProgress?
    private(set) var isScanning = false
    private(set) var isPausing = false
    private(set) var lastSummary: ScanSummary?
    private(set) var scanMessage: String?
    /// Similar photos rely on a Vision model that some environments lack.
    private(set) var canFindSimilar = true

    private(set) var selection: Set<String> = []
    private(set) var selectedAssets: [PhotoAssetRecord] = []
    /// Goes up whenever stored data changes, so screens know to reload.
    private(set) var revision = 0

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var observer: LibraryObserver?
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundID = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var resumeWhenActive = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var changedDuringScan = false
    @ObservationIgnored private var lastBackupTry = Date.distantPast

    init(environment: AppEnvironment, settings: AppSettings) {
        self.environment = environment
        self.settings = settings
        access = PhotoKitLibrary.currentAccess()
    }

    var canRunDeviceCheck: Bool { access.canRead && scanTask == nil }
    /// Adds up groups that wait for a decision. Pass one kind where photos and videos are shown apart.
    func waiting(_ types: [GroupType], _ kind: MediaKind? = nil) -> (groups: Int, items: Int, extra: Int64) {
        groupTotals.filter { types.contains($0.type) && (kind == nil || $0.kind == kind) }.reduce((0, 0, 0)) { ($0.0 + $1.groups, $0.1 + $1.items, $0.2 + $1.extraBytes) }
    }
    var hasScanned: Bool { stats.analyzed + stats.skipped > 0 }
    var selectedBytes: Int64 { selectedAssets.reduce(0) { $0 + $1.fileSize } }

    // MARK: Lifecycle

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        var wasInterrupted = false
        do {
            wasInterrupted = try await index.markInterruptedSessions()
            selection = Set(try await index.decisions(.selectedForDeletion).map(\.assetIdentifier))
        } catch { report(error) }
        await refresh()
        hasLoaded = true
        observeLibrary()
        catchUp(wasInterrupted: wasInterrupted)
        canFindSimilar = (try? await BlockingWork.run { VisionSupport.canFindSimilar }) ?? false
    }

    /// Carries on with a scan that was cut off, and looks for new photos when the last look is over an hour old.
    private func catchUp(wasInterrupted: Bool) {
        guard hasScanned, access.canRead, !isScanning, UIApplication.shared.applicationState != .background else { return }
        let age = lastSession.map { Date().timeIntervalSince($0.completionDate ?? $0.startDate) } ?? .infinity
        if (wasInterrupted && stats.pending > 0) || age > 3600 { startScan(retrySkipped: false) }
    }

    func refreshAccess() {
        access = PhotoKitLibrary.currentAccess()
        observeLibrary()
    }

    func requestAccess() async {
        access = await PhotoKitLibrary.requestAccess()
        observeLibrary()
    }

    private func observeLibrary() {
        guard observer == nil, access.canRead, hasStarted else { return }
        observer = LibraryObserver { [weak self] in Task { @MainActor in self?.libraryChanged() } }
    }

    /// Waits for changes to settle, then scans only what is new.
    private func libraryChanged() {
        changeTask?.cancel()
        changeTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            // A scan reads a snapshot, so whatever changes meanwhile needs another look afterwards.
            if isScanning { changedDuringScan = true; return }
            guard hasScanned, UIApplication.shared.applicationState == .active else { return }
            startScan(retrySkipped: false)
        }
    }

    func refresh() async {
        do {
            stats = try await index.stats(policy: settings.policy)
            years = try await index.countsByYear()
            categories = try await index.categoryTotals()
            lastSession = try await index.latestSession()
            groupTotals = try await index.groupTotals()
            screenRecordings = try await index.totals(.screenRecordings)
            blurryBytes = try await index.totals(.blurry).bytes
            // The index drops the mark of a photo that has changed, so it has the last word.
            selection = Set(try await index.decisions(.selectedForDeletion).map(\.assetIdentifier))
            selectedAssets = try await index.assets(selection.sorted())
            let known = Set(selectedAssets.map(\.id))
            if known != selection {
                // Photos deleted elsewhere drop out of the selection.
                try await index.setDecision(nil, for: Array(selection.subtracting(known)))
                selection = known
            }
            revision += 1
        } catch { report(error) }
    }

    // MARK: Scanning

    func startScan(retrySkipped: Bool = true) {
        guard scanTask == nil else { return }
        refreshAccess()
        guard access.canRead else { return }
        scanMessage = nil
        isScanning = true
        isPausing = false
        progress = ScanProgress()
        let options = settings.scanOptions(retrySkipped: retrySkipped), engine = environment.engine
        // Low priority, and inherited by all the work below, so scrolling and taps always come first.
        scanTask = Task(priority: .utility) {
            do {
                lastSummary = try await engine.scan(options) { p in Task { @MainActor [weak self] in self?.receive(p) } }
                Log.scan.info("Scan finished, whole library: \(self.lastSummary?.coversWholeLibrary ?? false)")
            } catch is CancellationError {
                scanMessage = resumeWhenActive ? nil : tr("Scan stopped. Everything finished so far is saved.")
            } catch ScanError.libraryLooksEmpty {
                scanMessage = tr("Photos returned an empty library, so nothing was changed. Try again in a moment. If it really is empty, erase the index in Settings.")
            } catch ScanError.noAccess {
                scanMessage = tr("PhotoWise can’t see your photos. Check access in Settings.")
            } catch {
                report(error)
            }
            scanTask = nil
            isScanning = false
            isPausing = false
            progress = nil
            endBackgroundTime()
            await refresh()
            if changedDuringScan {
                changedDuringScan = false
                libraryChanged()
            }
        }
    }

    private func receive(_ p: ScanProgress) {
        // Updates hop to the main actor one by one and may arrive after the scan has ended.
        guard isScanning, p.fraction >= (progress?.fraction ?? 0) else { return }
        progress = p
        if p.isPaused { isPausing = false }
    }

    func pauseScan() {
        isPausing = true
        Task { await environment.engine.pause() }
    }

    func resumeScan() {
        isPausing = false
        progress?.isPaused = false
        Task { await environment.engine.resume() }
    }

    func cancelScan() { scanTask?.cancel() }

    /// Runs one scan to the end, for the background task.
    func scanInBackground() async {
        // Before the first unlock after a restart the saved index can't be read, so there is nothing useful to do.
        guard !environment.isTemporary else { return }
        await start()
        guard access.canRead, scanTask == nil else { return }
        startScan(retrySkipped: false)
        await scanTask?.value
    }

    func enteredBackground() {
        // A paused scan just sleeps with the app and is still paused afterwards.
        guard isScanning, progress?.isPaused != true, !isPausing, backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Finish scan batch") { [weak self] in
            Task { @MainActor in
                self?.resumeWhenActive = true
                self?.cancelScan()
                self?.endBackgroundTime()
            }
        }
    }

    func becameActive() {
        endBackgroundTime()
        refreshAccess()
        if environment.isTemporary {
            environment = .live()
            hasStarted = false
            Task { await start() }
            return
        }
        backUpWhenOpened()
        guard hasStarted else { return }
        if !resumeWhenActive { catchUp(wasInterrupted: false) }
        if resumeWhenActive {
            resumeWhenActive = false
            Task {
                await scanTask?.value
                startScan(retrySkipped: false)
            }
        }
    }

    private func endBackgroundTime() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }

    /// Applies a new similarity level to results that are already saved.
    func regroup() {
        guard hasScanned, scanTask == nil else { return }
        isScanning = true
        var p = ScanProgress()
        p.stage = .grouping
        progress = p
        scanTask = Task {
            do { try await environment.engine.regroup(settings.scanOptions()) } catch { report(error) }
            scanTask = nil
            isScanning = false
            progress = nil
            await refresh()
        }
    }

    // MARK: Automatic backup

    @discardableResult
    func backUp(searches: Bool, onlyLook: Bool = false) async -> AutoBackupService.Summary? {
        let s = await autoBackup.run(environment: environment, policy: settings.policy, searches: searches, onlyLook: onlyLook)
        // The list of videos may have grown.
        if s?.found == true, hasLoaded { await refresh() }
        return s
    }

    /// When the app comes to the front. Looks only where the computer was before, so it stays quiet on other people's Wi-Fi.
    private func backUpWhenOpened() {
        guard autoBackup.isOn, autoBackup.computer != nil, !autoBackup.isRunning, Date().timeIntervalSince(lastBackupTry) > 300 else { return }
        lastBackupTry = Date()
        Task { await backUp(searches: false) }
    }

    // MARK: Selection

    func isSelected(_ id: String) -> Bool { selection.contains(id) }

    /// For the count on the selection bar.
    var hasSelection: Bool { !selection.isEmpty }

    func toggle(_ id: String) async { await setSelected(!selection.contains(id), [id]) }

    func setSelected(_ selected: Bool, _ ids: [String]) async {
        do {
            try await index.setDecision(selected ? .selectedForDeletion : nil, for: ids)
            if selected { selection.formUnion(ids) } else { selection.subtract(ids) }
            selectedAssets = try await index.assets(selection.sorted())
        } catch { report(error) }
    }

    func clearSelection() async { await setSelected(false, Array(selection)) }

    // MARK: Deletion

    func deletionManager() -> DeletionManager {
        DeletionManager(library: environment.library, index: index, policy: settings.policy)
    }

    func finishedDeletion(_ r: DeletionReport) async {
        let gone = r.deleted + r.alreadyMissing
        selection.subtract(gone)
        AssetImages.shared.forget(gone)
        await refresh()
        regroup()
    }

    func eraseIndex() async {
        cancelScan()
        await scanTask?.value
        do { try await index.eraseAll() } catch { report(error) }
        selection = []
        lastSummary = nil
        await refresh()
    }

    func report(_ error: Error) {
        Log.app.error("\(String(describing: error), privacy: .public)")
        if (error as? DatabaseError)?.isDiskFull == true {
            scanMessage = tr("This iPhone is out of space, so results can’t be saved. Free a little space, then continue. Finished work is kept.")
        } else {
            scanMessage = tr("Something went wrong: \(error.localizedDescription)")
        }
    }
}
