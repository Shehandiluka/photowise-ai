import SwiftUI

@main
struct PhotoWiseAIApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(delegate.model)
                .environment(delegate.model.settings)
                .task { await delegate.model.start() }
        }
        .onChange(of: phase) { _, new in
            switch new {
            case .active: delegate.model.becameActive()
            case .background:
                delegate.model.enteredBackground()
                BackgroundScan.schedule(enabled: delegate.model.settings.scanInBackground && delegate.model.hasScanned)
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let model: AppModel

    override init() {
        PadBundle.installIfNeeded()
        #if DEBUG
        // UI tests start from a clean slate. Photos are never touched.
        if ProcessInfo.processInfo.arguments.contains("-resetForTesting") {
            try? FileManager.default.removeItem(at: AppEnvironment.indexFolder)
            if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        }
        #endif
        model = AppModel(environment: .live(), settings: AppSettings())
        super.init()
        model.settings.apply()
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundScan.register(model: model)
        return true
    }
}
