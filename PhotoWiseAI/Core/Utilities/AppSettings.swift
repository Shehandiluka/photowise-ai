import Foundation
import Observation
import PhotoWiseCore

enum SimilarityLevel: String, CaseIterable, Identifiable {
    case strict, balanced, relaxed
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var explanation: String {
        switch self {
        case .strict: return tr("Groups only photos that are almost the same.")
        case .balanced: return tr("Groups shots of the same moment from slightly different angles.")
        case .relaxed: return tr("Groups more loosely. Expect some photos that don’t belong together.")
        }
    }
    var grouping: GroupingSettings {
        switch self {
        case .strict: return .strict
        case .balanced: return .balanced
        case .relaxed: return .relaxed
        }
    }
}

/// User choices, kept in UserDefaults.
@MainActor @Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") } }
    var similarity: SimilarityLevel { didSet { defaults.set(similarity.rawValue, forKey: "similarity") } }
    var similarOnAnyDate: Bool { didSet { defaults.set(similarOnAnyDate, forKey: "similarOnAnyDate") } }
    var classifyPhotos: Bool { didSet { defaults.set(classifyPhotos, forKey: "classifyPhotos") } }
    var recentDays: Int { didSet { defaults.set(recentDays, forKey: "recentDays") } }
    var scanInBackground: Bool { didSet { defaults.set(scanInBackground, forKey: "scanInBackground") } }
    var gridColumns: Int { didSet { defaults.set(gridColumns, forKey: "gridColumns") } }
    /// Whether previews kept in iCloud may be fetched by Photos without asking each time.
    var cloudPreviews: CloudPreviews { didSet { defaults.set(cloudPreviews.rawValue, forKey: "cloudPreviews"); NetworkPolicy.shared.preference = cloudPreviews } }
    /// What the user told us about their own Google Photos backup. PhotoWise cannot check it.
    var backupConfirmedAt: Date? { didSet { defaults.set(backupConfirmedAt, forKey: "backupConfirmedAt") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
        similarity = defaults.string(forKey: "similarity").flatMap(SimilarityLevel.init) ?? .balanced
        similarOnAnyDate = defaults.bool(forKey: "similarOnAnyDate")
        classifyPhotos = defaults.object(forKey: "classifyPhotos") as? Bool ?? true
        recentDays = defaults.object(forKey: "recentDays") as? Int ?? 30
        scanInBackground = defaults.object(forKey: "scanInBackground") as? Bool ?? true
        gridColumns = defaults.object(forKey: "gridColumns") as? Int ?? 3
        cloudPreviews = defaults.string(forKey: "cloudPreviews").flatMap(CloudPreviews.init) ?? .always
        backupConfirmedAt = defaults.object(forKey: "backupConfirmedAt") as? Date
    }

    /// Property observers don't run during init, so the shared policy is told once at launch.
    func apply() { NetworkPolicy.shared.preference = cloudPreviews }

    var policy: ProtectionPolicy { ProtectionPolicy(recentDays: recentDays) }

    func scanOptions(retrySkipped: Bool = true) -> ScanOptions {
        var grouping = similarity.grouping
        grouping.similarOnAnyDate = similarOnAnyDate
        return ScanOptions(classify: classifyPhotos, grouping: grouping, policy: policy, retrySkipped: retrySkipped, concurrency: {
            let info = ProcessInfo.processInfo
            switch info.thermalState {
            case .critical: return 1
            case .serious: return 2
            default: return info.isLowPowerModeEnabled ? 2 : min(4, max(1, info.activeProcessorCount - 1))
            }
        })
    }
}
