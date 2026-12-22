import Foundation
import Observation
import PhotoWiseCore

enum SimilarityLevel: String, CaseIterable, Identifiable {
    case strict, balanced, relaxed
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var explanation: String {
        switch self {
        case .strict: return "Groups only photos that are almost the same."
        case .balanced: return "Groups shots of the same moment from slightly different angles."
        case .relaxed: return "Groups more loosely. Expect some photos that don’t belong together."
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
    var classifyPhotos: Bool { didSet { defaults.set(classifyPhotos, forKey: "classifyPhotos") } }
    var recentDays: Int { didSet { defaults.set(recentDays, forKey: "recentDays") } }
    var scanInBackground: Bool { didSet { defaults.set(scanInBackground, forKey: "scanInBackground") } }
    /// What the user told us about their own Google Photos backup. PhotoWise cannot check it.
    var backupConfirmedAt: Date? { didSet { defaults.set(backupConfirmedAt, forKey: "backupConfirmedAt") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
        similarity = defaults.string(forKey: "similarity").flatMap(SimilarityLevel.init) ?? .balanced
        classifyPhotos = defaults.object(forKey: "classifyPhotos") as? Bool ?? true
        recentDays = defaults.object(forKey: "recentDays") as? Int ?? 30
        scanInBackground = defaults.object(forKey: "scanInBackground") as? Bool ?? true
        backupConfirmedAt = defaults.object(forKey: "backupConfirmedAt") as? Date
    }

    var policy: ProtectionPolicy { ProtectionPolicy(recentDays: recentDays) }

    func scanOptions(retrySkipped: Bool = true) -> ScanOptions {
        ScanOptions(classify: classifyPhotos, grouping: similarity.grouping, policy: policy, retrySkipped: retrySkipped, concurrency: {
            let info = ProcessInfo.processInfo
            switch info.thermalState {
            case .critical: return 1
            case .serious: return 2
            default: return info.isLowPowerModeEnabled ? 2 : min(4, max(1, info.activeProcessorCount - 1))
            }
        })
    }
}
