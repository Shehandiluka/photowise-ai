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
        for type in GroupType.allCases { out[type.rawValue] = try await index.reviewGroups(type).map { "\($0.items.count)" }.joined(separator: ",") }
        out["blurry"] = "\(try await index.stats().blurry)"
        out["categories"] = try await index.categoryTotals().map { "\($0.key.rawValue):\($0.value.count)" }.sorted().joined(separator: ",")
        do {
            _ = try await analyzer.analyze(PhotoAssetRecord(id: "missing/L0/001", kind: .image, creationDate: nil, pixelWidth: 1, pixelHeight: 1), classify: false)
        } catch let failure as AnalysisFailure { out["missing"] = failure.reason.rawValue }
        out["missingExists"] = "\(await library.existing(["missing/L0/001"]).count)"
        return out.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "\n")
    }
}
#endif
