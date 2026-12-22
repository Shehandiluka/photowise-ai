import Foundation
import Photos
import PhotoWiseCore
import UIKit

/// Time spent per stage, added up over parallel work, so it can exceed the clock time.
final class StageTimings: @unchecked Sendable {
    private let lock = NSLock()
    private var preview = Duration.zero, analysis = Duration.zero, count = 0
    func add(preview p: Duration, analysis a: Duration) { lock.withLock { preview += p; analysis += a; count += 1 } }
    var averages: (preview: Double, analysis: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard count > 0 else { return (0, 0) }
        let ms = Duration.milliseconds(1), n = Double(count)
        let p: Double = preview / ms, a: Double = analysis / ms
        return (p / n, a / n)
    }
}

/// Samples what iOS lets an app measure about itself, twice a second.
@MainActor
final class ResourceMonitor {
    private(set) var peakMemory = 0.0
    private(set) var startMemory = ResourceMonitor.memoryMB()
    private(set) var thermal: [String: Double] = [:]
    private(set) var worstThermal = ProcessInfo.ThermalState.nominal
    private(set) var leftForeground = false
    private let startCPU = ResourceMonitor.cpuSeconds()
    private let startBattery: Float
    private var task: Task<Void, Never>?

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        startBattery = UIDevice.current.batteryLevel
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func sample() {
        peakMemory = max(peakMemory, Self.memoryMB())
        let state = ProcessInfo.processInfo.thermalState
        thermal[Self.name(state), default: 0] += 0.5
        if state.rawValue > worstThermal.rawValue { worstThermal = state }
        if UIApplication.shared.applicationState == .background { leftForeground = true }
    }

    func stop() { sample(); task?.cancel() }
    var cpu: Double { Self.cpuSeconds() - startCPU }
    /// Percentage points. iOS reports the level in coarse steps, so short runs often show 0.
    var batteryUsed: Double? {
        let now = UIDevice.current.batteryLevel
        return startBattery < 0 || now < 0 ? nil : Double(startBattery - now) * 100
    }

    static func name(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    /// The same figure Xcode's memory gauge and iOS's own limit use.
    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
}

/// Stops after a number of items, so 1,000 and 10,000 can be measured on a larger library.
private struct CappedLibrary: AssetLibrary {
    struct Full: Error {}
    let base = PhotoKitLibrary()
    let limit: Int
    private let sent = Sent()
    private actor Sent {
        var n = 0
        func take(_ count: Int, of limit: Int) -> Int { let k = min(count, limit - n); n += k; return k }
        func reset() { n = 0 }
    }
    init(limit: Int) { self.limit = limit }

    func access() async -> LibraryAccess { await base.access() }
    func enumerate(batchSize: Int, _ body: @Sendable ([PhotoAssetRecord]) async throws -> Void) async throws {
        await sent.reset()
        do {
            try await base.enumerate(batchSize: batchSize) { batch in
                let k = await sent.take(batch.count, of: limit)
                if k > 0 { try await body(Array(batch.prefix(k))) }
                if k < batch.count { throw Full() }
            }
        } catch is Full {}
    }
    func details(for assets: [PhotoAssetRecord]) async throws -> [PhotoAssetRecord] { try await base.details(for: assets) }
    func existing(_ ids: [String]) async -> [String: PhotoAssetRecord] { await base.existing(ids) }
    func delete(_ ids: [String]) async throws { throw DeletionError.noAccess } // A check never deletes.
}

enum DeviceCheck {
    /// Measures a full scan and a repeat scan with a throwaway index. The user's own index and photos are not touched.
    @MainActor
    static func run(limit: Int, settings: AppSettings, progress: @escaping @Sendable (ScanProgress) -> Void) async throws -> String {
        let folder = URL.temporaryDirectory.appending(path: "device-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let timings = StageTimings(), monitor = ResourceMonitor()
        defer { monitor.stop() }
        let cacheBefore = size(of: .cachesDirectory)
        let index = try PhotoIndex(path: folder.appending(path: "check.sqlite").path(percentEncoded: false))
        let engine = ScanEngine(library: CappedLibrary(limit: limit), analyzer: PhotoKitAnalyzer(timings: timings), index: index)
        let full = try await engine.scan(settings.scanOptions(), report: progress)
        let fullCPU = monitor.cpu, databaseSize = size(of: folder)
        let repeated = try await engine.scan(settings.scanOptions(retrySkipped: false), report: progress)
        monitor.stop()
        let stats = try await index.stats(), t = timings.averages, info = ProcessInfo.processInfo
        let cores = Double(info.activeProcessorCount)

        func n(_ v: Double, _ digits: Int = 1) -> String { String(format: "%.\(digits)f", v) }
        var lines: [String] = []
        lines.append("PhotoWise AI device check")
        lines.append("app=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "?"))")
        lines.append("date=\(Date().formatted(.iso8601))")
        lines.append("device=\(model()) iOS \(UIDevice.current.systemVersion)")
        lines.append("access=\(full.access.rawValue)")
        lines.append("requested=\(limit == .max ? "all" : "\(limit)")")
        lines.append("items=\(full.totalAssets) photos=\(stats.images) videos=\(stats.videos)")
        lines.append("analyzed=\(full.analyzed) skipped=\(full.skipped)")
        lines.append("skip_reasons=\(full.skipReasons.map { "\($0.key.rawValue):\($0.value)" }.sorted().joined(separator: ","))")
        lines.append("full_scan_s=\(n(full.duration))")
        lines.append("per_item_ms=\(n(full.duration * 1000 / Double(max(1, full.totalAssets))))")
        lines.append("repeat_scan_s=\(n(repeated.duration, 2))")
        lines.append("preview_ms=\(n(t.preview)) analysis_ms=\(n(t.analysis))")
        lines.append("cpu_s=\(n(fullCPU)) cpu_share=\(n(fullCPU / max(full.duration, 0.1) / cores * 100, 0))% of \(Int(cores)) cores")
        lines.append("memory_start_mb=\(n(monitor.startMemory, 0)) memory_peak_mb=\(n(monitor.peakMemory, 0))")
        lines.append("thermal_worst=\(ResourceMonitor.name(monitor.worstThermal)) thermal_seconds=\(monitor.thermal.map { "\($0.key):\(Int($0.value))" }.sorted().joined(separator: ","))")
        lines.append("battery_used_points=\(monitor.batteryUsed.map { n($0, 0) } ?? "unknown") charging=\(UIDevice.current.batteryState != .unplugged) low_power=\(info.isLowPowerModeEnabled)")
        lines.append("database_mb=\(n(Double(databaseSize) / 1_048_576)) cache_growth_mb=\(n(Double(size(of: .cachesDirectory) - cacheBefore) / 1_048_576))")
        lines.append("groups=\(GroupType.allCases.map { "\($0.rawValue):\(stats.groupCounts[$0] ?? 0)" }.joined(separator: ",")) blurry=\(stats.blurry)")
        lines.append("exact_unverified=\(full.unverifiedCandidates) sizes_reported=\(stats.exactSizeCount)")
        lines.append("originals_local=\(stats.localOriginals) originals_icloud=\(stats.cloudOriginals) unknown=\(stats.unknownLocation)")
        lines.append("similar_model=\(VisionSupport.canFindSimilar)")
        lines += await pictures(try await index.list(.all, limit: 20_000).map(\.asset))
        if monitor.leftForeground { lines.append("warning=PhotoWise left the screen during the check, so times are not reliable") }
        return lines.joined(separator: "\n")
    }

    /// How fast and how sharp the pictures on screen are, with the user's own iCloud setting.
    @MainActor
    private static func pictures(_ assets: [PhotoAssetRecord]) async -> [String] {
        var lines: [String] = []
        for (level, count, w, h) in [(ImageLevel.grid, 60, 130.0, 130.0), (.review, 12, 180, 240)] {
            for kind in [MediaKind.image, .video] {
                let sample = assets.filter { $0.kind == kind }.shuffled().prefix(count)
                guard !sample.isEmpty else { continue }
                var times: [Double] = [], sharp = 0, problems: [String: Int] = [:]
                AssetImages.shared.releaseMemory()
                for a in sample {
                    let r = ImageRequest(asset: a, level: level, viewWidth: w, viewHeight: h, scale: 3, fills: level == .grid), t = ContinuousClock.now
                    for await e in AssetImages.shared.pipeline.events(for: r, allowNetwork: NetworkPolicy.shared.allowsAutomaticDownloads) {
                        if case .final = e { sharp += 1; let took: Double = (ContinuousClock.now - t) / Duration.milliseconds(1); times.append(took) }
                        if case .problem(let p) = e { problems["\(p)", default: 0] += 1 }
                    }
                }
                times.sort()
                func at(_ q: Double) -> String { times.isEmpty ? "-" : String(format: "%.0f", times[min(times.count - 1, Int(Double(times.count) * q))]) }
                lines.append("\(level)_\(kind)=sharp \(sharp) of \(sample.count), ms p50 \(at(0.5)) p95 \(at(0.95))" + (problems.isEmpty ? "" : ", " + problems.map { "\($0.key) \($0.value)" }.sorted().joined(separator: " ")))
            }
        }
        lines.append("icloud_previews=\(NetworkPolicy.shared.preference.rawValue) online=\(NetworkPolicy.shared.isOnline)")
        return lines
    }

    private static func size(of folder: URL) -> Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])?.compactMap { $0 as? URL } ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
    }

    private static func model() -> String {
        var s = utsname()
        uname(&s)
        return withUnsafeBytes(of: &s.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// Draws a small set of pictures and adds them to Photos, so deletion can be tried on things nobody will miss.
enum TestPhotos {
    static let albumName = "PhotoWise Test"
    static let count = 13

    static func add() async throws {
        let old = Date(timeIntervalSince1970: 1_577_880_000) // 1 January 2020, so none counts as recent.
        struct Item { var data: Data; var date: Date; var name: String; var favorite = false }
        var items: [Item] = []
        let a = picture(1), b = picture(2), f = picture(3), r = picture(4)
        // Two pairs of identical files.
        for (i, d) in [a, a, b, b].enumerated() { items.append(Item(data: jpeg(d), date: old + Double(i / 2) * 86_400, name: "IMG_90\(10 + i).JPG")) }
        // An identical pair in which one is a favorite.
        items.append(Item(data: jpeg(f), date: old + 3 * 86_400, name: "IMG_9020.JPG", favorite: true))
        items.append(Item(data: jpeg(f), date: old + 3 * 86_400, name: "IMG_9021.JPG"))
        // A photo and a smaller copy of it, as a chat app would save it.
        items.append(Item(data: jpeg(r), date: old + 5 * 86_400, name: "IMG_9030.JPG"))
        items.append(Item(data: jpeg(picture(4, size: 1200), quality: 0.6), date: old + 6 * 86_400, name: "IMG-20200107-WA0001.JPG"))
        // Four shots one second apart.
        for i in 0..<4 { items.append(Item(data: jpeg(picture(5, shift: CGFloat(i) * 0.004)), date: old + 8 * 86_400 + Double(i), name: "IMG_90\(40 + i).JPG")) }
        // One out of focus.
        items.append(Item(data: jpeg(picture(6, size: 90, output: 2400)), date: old + 10 * 86_400, name: "IMG_9050.JPG"))
        assert(items.count == count)

        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var album: PHAssetCollection?
        existing.enumerateObjects { c, _, stop in if c.localizedTitle == albumName { album = c; stop.pointee = true } }
        let target = album, all = items
        try await PHPhotoLibrary.shared().performChanges {
            let placeholders = all.compactMap { item -> PHObjectPlaceholder? in
                let request = PHAssetCreationRequest.forAsset(), options = PHAssetResourceCreationOptions()
                options.originalFilename = item.name
                request.addResource(with: .photo, data: item.data, options: options)
                request.creationDate = item.date
                request.isFavorite = item.favorite
                return request.placeholderForCreatedAsset
            }
            let change = target.flatMap { PHAssetCollectionChangeRequest(for: $0) } ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            change.addAssets(placeholders as NSArray)
        }
    }

    private static func jpeg(_ image: UIImage, quality: CGFloat = 0.9) -> Data { image.jpegData(compressionQuality: quality) ?? Data() }

    /// Bold shapes with "TEST" across them. The same seed gives the same picture at any size.
    private static func picture(_ seed: UInt64, size: CGFloat = 2400, output: CGFloat? = nil, shift: CGFloat = 0) -> UIImage {
        var state = seed &* 0x9E3779B97F4A7C15 | 1
        func u() -> CGFloat {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return CGFloat(state % 10_000) / 10_000
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let canvas = CGSize(width: size, height: size * 0.75)
        let drawn = UIGraphicsImageRenderer(size: canvas, format: format).image { c in
            UIColor(hue: u(), saturation: 0.35, brightness: 0.85, alpha: 1).setFill()
            c.fill(CGRect(origin: .zero, size: canvas))
            for _ in 0..<16 {
                UIColor(hue: u(), saturation: 0.4 + u() * 0.5, brightness: 0.25 + u() * 0.7, alpha: 1).setFill()
                let r = CGRect(x: (u() - 0.1 + shift) * size, y: (u() - 0.1) * size * 0.75, width: (0.06 + u() * 0.3) * size, height: (0.06 + u() * 0.3) * size)
                if u() > 0.5 { c.cgContext.fillEllipse(in: r) } else { c.fill(r) }
            }
            ("TEST" as NSString).draw(at: CGPoint(x: size * 0.06, y: size * 0.3), withAttributes: [.font: UIFont.systemFont(ofSize: size * 0.2, weight: .black), .foregroundColor: UIColor.white.withAlphaComponent(0.85)])
        }
        guard let output else { return drawn }
        // Blown up from a tiny original, so nothing in it is sharp.
        let large = CGSize(width: output, height: output * 0.75)
        return UIGraphicsImageRenderer(size: large, format: format).image { c in
            c.cgContext.interpolationQuality = .high
            drawn.draw(in: CGRect(origin: .zero, size: large))
        }
    }
}
