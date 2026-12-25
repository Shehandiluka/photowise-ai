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

/// Another chance to send large videos: at night, while the phone charges on Wi-Fi.
enum BackgroundBackup {
    static let identifier = "com.swiftlabslk.photowiseai.backup"

    static func register(model: AppModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let work = Task { @MainActor in
                let s = await model.backUp(searches: false)
                task.setTaskCompleted(success: s?.found == true)
                schedule(enabled: model.autoBackup.isOn && model.autoBackup.computer != nil)
            }
            task.expirationHandler = {
                work.cancel()
                Task { @MainActor in model.autoBackup.stop() }
            }
        }
    }

    static func schedule(enabled: Bool) {
        guard enabled else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 3600)
        do { try BGTaskScheduler.shared.submit(request) } catch { Log.app.notice("Background backup not scheduled: \(error.localizedDescription, privacy: .public)") }
    }
}
