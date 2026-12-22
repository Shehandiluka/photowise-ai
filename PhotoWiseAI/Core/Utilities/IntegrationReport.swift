#if DEBUG
import Photos
import PhotoWiseCore
import SwiftUI

/// Debug builds only. Runs the real PhotoKit services against the library with a throwaway index and prints what they
/// found, so a UI test can check it. Doing it in the app itself uses the permission the user (or UI test) gave.
struct IntegrationReportView: View {
    @State private var report = ""
    @State private var stage = "starting"
    var body: some View {
        ScrollView {
            if report.isEmpty { Text(stage).accessibilityIdentifier("integrationStage") } else {
                Text(report).font(.caption.monospaced()).accessibilityIdentifier("integrationReport")
            }
        }
            .task(priority: .utility) {
                do {
                    report = try await Self.run { p in Task { @MainActor in stage = "\(p.stage.rawValue) \(p.analyzed)/\(p.discovered)" } }
                } catch { report = "error=\(error)" }
                // Also as a file, which the build can read without going through the screen.
                try? report.write(to: .documentsDirectory.appending(path: "integration-report.txt"), atomically: true, encoding: .utf8)
            }
    }

    /// The largest upright photo. In the test library that one is stored sideways, with an EXIF rotation.
    private static func biggestPhoto(_ all: [IndexedPhoto]) -> PhotoAssetRecord? {
        all.map(\.asset).filter { $0.kind == .image && $0.pixelHeight > $0.pixelWidth && !$0.isScreenshot }.max { a, b in a.megapixels < b.megapixels }
    }

    private static func run(_ progress: @escaping @Sendable (ScanProgress) -> Void) async throws -> String {
        let library = PhotoKitLibrary(), analyzer = PhotoKitAnalyzer(), index = try PhotoIndex.inMemory()
        var out: [String: String] = ["access": PhotoKitLibrary.currentAccess().rawValue, "photoKitCount": "\(PHAsset.fetchAssets(with: nil).count)"]
        let summary = try await ScanEngine(library: library, analyzer: analyzer, index: index).scan(report: progress)
        let all = try await index.list(.all, limit: 10_000)
        out["ids"] = "\(Set(all.map(\.id)).count)"
        out["analyzed"] = "\(summary.analyzed)"
        out["skipped"] = "\(summary.skipped)"
        out["unverified"] = "\(summary.unverifiedCandidates)"
        out["whole"] = "\(summary.coversWholeLibrary)"
        out["seconds"] = String(format: "%.1f", summary.duration)
        out["exactSizes"] = "\(all.filter(\.asset.isFileSizeExact).count)"
        out["screenshots"] = "\(all.filter(\.asset.isScreenshot).count)"
        out["recordings"] = "\(all.filter(\.asset.isScreenRecording).count)"
        out["savedElsewhere"] = "\(all.filter { $0.asset.traits.contains(.savedFromElsewhere) }.count)"
        out["judgedSharpness"] = "\(all.filter { $0.quality?.sharpness != nil }.count)"
        out["similarModel"] = "\(VisionSupport.canFindSimilar)"
        for type in GroupType.allCases { out[type.rawValue] = try await index.reviewGroups(type, kind: .image).map { "\($0.items.count)" }.joined(separator: ",") }
        out["nearVideos"] = try await index.reviewGroups(.near, kind: .video).map { "\($0.items.count):\($0.group.level)" }.joined(separator: ",")
        let s = try await index.stats()
        out["local"] = "\(s.localOriginals)"
        out["cloud"] = "\(s.cloudOriginals)"
        let countsAgree = s.otherPhotos + s.screenshots + s.videos == s.totalAssets
        let bytesAgree = s.otherPhotoBytes + s.screenshotBytes + s.videoBytes == s.totalBytes
        out["slices"] = countsAgree && bytesAgree ? "true" : "false"
        // What the screens would really get, at each level, on this display.
        if let big = Self.biggestPhoto(all) {
            out["biggest"] = "\(big.pixelWidth)x\(big.pixelHeight)"
            let places: [(ImageLevel, Double, Double, Bool)] = [(.grid, 130, 130, true), (.review, 180, 240, false), (.full, 400, 700, false)]
            for (level, w, h, fills) in places {
                let request = ImageRequest(asset: big, level: level, viewWidth: w, viewHeight: h, scale: 3, fills: fills)
                var last = "none", previews = 0
                for await e in AssetImages.shared.pipeline.events(for: request, allowNetwork: false) {
                    if case .preview = e { previews += 1 }
                    if case .final(let i) = e { last = "\(Int(i.size.width * i.scale))x\(Int(i.size.height * i.scale))" }
                    if case .problem(let p) = e { last = "problem-\(p)" }
                }
                out["pixels_\(level)"] = "\(last) wanted=\(request.target.width)x\(request.target.height) previews=\(previews)"
            }
        }
        if let video = all.map(\.asset).first(where: { $0.kind == .video }), let frames = await AssetImages.shared.frames(for: video, edge: 360, allowNetwork: false) {
            out["videoFrames"] = "\(frames.count) at \(Int(frames[0].size.width))x\(Int(frames[0].size.height)) of \(video.pixelWidth)x\(video.pixelHeight)"
        }
        out["blurry"] = "\(try await index.stats().blurry)"
        out["categories"] = try await index.categoryTotals().map { "\($0.key.rawValue):\($0.value.count)" }.sorted().joined(separator: ",")
        do {
            _ = try await analyzer.analyze(PhotoAssetRecord(id: "missing/L0/001", kind: .image, creationDate: nil, pixelWidth: 1, pixelHeight: 1), classify: false)
        } catch let failure as AnalysisFailure { out["missing"] = failure.reason.rawValue }
        out["missingExists"] = "\(await library.existing(["missing/L0/001"]).count)"
        let lines: [String] = out.map { pair -> String in pair.key + "=" + pair.value }
        return lines.sorted().joined(separator: "\n")
    }
}
#endif
