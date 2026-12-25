import AppIntents
import Foundation
import PhotoWiseCore

/// What a Shortcuts automation runs when the iPhone joins the Wi-Fi of the paired computer.
struct BackUpVideosIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Back up large videos"
    static let description = IntentDescription("Sends videos of 100 MB or more to the computer you connected in PhotoWise. Nothing is deleted.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let model = AppDelegate.shared?.model, model.autoBackup.computer != nil else { return .result(value: tr("Connect a computer in PhotoWise first.")) }
        model.autoBackup.startedByShortcuts()
        guard model.autoBackup.isOn else { return .result(value: tr("Automatic backup is off in PhotoWise.")) }
        #if compiler(>=6.4)
        // From iOS 27 on a backup may take as long as it needs, and iOS shows its progress on the Lock Screen.
        if #available(iOS 27.0, *) {
            do {
            let text = try await performBackgroundTask { @MainActor in
                let watcher = Task { @MainActor in
                    while !Task.isCancelled { show(model.autoBackup.state); try? await Task.sleep(for: .seconds(1)) }
                }
                defer { watcher.cancel() }
                return await withTaskCancellationHandler { Self.text(await model.backUp(searches: true)) } onCancel: { Task { @MainActor in model.autoBackup.stop() } }
            }
            return .result(value: text)
            } catch {
                // Without the extra time there is still the usual half minute.
                Log.app.error("Long backup refused: \(String(describing: error), privacy: .public)")
                if error is CancellationError || Task.isCancelled { throw error }
            }
        }
        #endif
        // Older versions of iOS give an action 30 seconds. Stopping by ourselves keeps what was sent, and the next run goes on from there.
        let limit = Task { @MainActor in
            try await Task.sleep(for: .seconds(26))
            model.autoBackup.stop()
        }
        defer { limit.cancel() }
        return .result(value: Self.text(await model.backUp(searches: true)))
    }

    @MainActor
    private func show(_ state: AutoBackupService.State) {
        progress.totalUnitCount = 1000
        progress.localizedDescription = tr("Backing up videos")
        if case .sending(let p) = state {
            progress.completedUnitCount = Int64(p.fraction * 1000)
            progress.localizedAdditionalDescription = tr("\(p.bytesDone.fileSizeText) of \(p.bytes.fileSizeText)")
        } else {
            progress.localizedAdditionalDescription = tr("Looking for the computer")
        }
    }

    @MainActor
    private static func text(_ s: AutoBackupService.Summary?) -> String {
        guard let s, s.found else { return tr("The computer didn’t answer.") }
        return s.waiting == 0 ? tr("All large videos are on the computer.") : tr("\(plural(s.waiting, "video")) still to send.")
    }
}

#if compiler(>=6.4)
@available(iOS 27.0, *)
extension BackUpVideosIntent: LongRunningIntent {}
#endif

/// Makes the action easy to find in Shortcuts.
struct PhotoWiseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: BackUpVideosIntent(), phrases: ["Back up large videos with \(.applicationName)"], shortTitle: "Back up large videos", systemImageName: "laptopcomputer.and.arrow.down")
    }
}
