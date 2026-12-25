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
                BackgroundBackup.schedule(enabled: delegate.model.autoBackup.isOn && delegate.model.autoBackup.computer != nil)
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let model: AppModel
    /// For Shortcuts, which starts the app without any screen.
    private(set) static weak var shared: AppDelegate?

    override init() {
        #if DEBUG
        // UI tests start from a clean slate. Photos are never touched.
        if ProcessInfo.processInfo.arguments.contains("-resetForTesting") {
            try? FileManager.default.removeItem(at: AppEnvironment.indexFolder)
            if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        }
        #endif
        model = AppModel(environment: .live(), settings: AppSettings())
        super.init()
        Self.shared = self
        model.settings.apply()
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundScan.register(model: model)
        BackgroundBackup.register(model: model)
        return true
    }
}
