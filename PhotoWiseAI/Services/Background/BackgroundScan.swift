import BackgroundTasks
import Foundation
import PhotoWiseMedia

enum VisionSupport {
    static var canFindSimilar: Bool { VisionAnalyzer.hasWorkingFeaturePrints }
}

/// Asks iOS to finish or refresh the scan while the phone is charging. iOS decides if and when it happens.
enum BackgroundScan {
    static let identifier = "com.swiftlabslk.photowiseai.scan"

    static func register(model: AppModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let work = Task { @MainActor in
                await model.scanInBackground()
                task.setTaskCompleted(success: !Task.isCancelled)
                schedule(enabled: model.settings.scanInBackground)
            }
            task.expirationHandler = {
                work.cancel()
                // The engine saves every finished batch, so stopping here loses almost nothing.
                Task { @MainActor in model.cancelScan() }
            }
        }
    }

    static func schedule(enabled: Bool) {
        guard enabled else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        do { try BGTaskScheduler.shared.submit(request) } catch { Log.app.notice("Background scan not scheduled: \(error.localizedDescription, privacy: .public)") }
    }
}
