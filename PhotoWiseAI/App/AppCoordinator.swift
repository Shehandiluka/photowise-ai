import Observation
import PhotoWiseCore
import SwiftUI

enum AppTab: Hashable { case home, clean, library, storage, settings }

enum Route: Hashable {
    case scan
    case groups(GroupType, MediaKind?)
    case review([GroupType], MediaKind?, GroupOrder, startAt: String?)
    case screenshots
    case blurry
    case videos(recordingsOnly: Bool)
    case category(PhotoCategory)
    case skipped
    case googlePhotos
    case privacy
    case permissions
    case deviceCheck
    case backup
    case autoBackup
}

@MainActor @Observable
final class AppCoordinator {
    var tab: AppTab = .home
    var paths: [AppTab: [Route]] = [:]
    var isDeleting = false
    /// A computer whose code was just scanned, waiting for the user's yes.
    var offered: PairedComputer?

    func openAutoBackup() {
        isDeleting = false
        tab = .storage
        paths[.storage] = [.backup, .autoBackup]
    }

    func path(_ tab: AppTab) -> Binding<[Route]> {
        Binding { self.paths[tab] ?? [] } set: { self.paths[tab] = $0 }
    }
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-integrationReport") { IntegrationReportView() } else { app }
        #else
        app
        #endif
    }

    @ViewBuilder
    private var app: some View {
        if settings.hasOnboarded { MainTabs() } else { OnboardingView() }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @State private var coordinator = AppCoordinator()

    var body: some View {
        @Bindable var coordinator = coordinator
        TabView(selection: $coordinator.tab) {
            stack(.home) { DashboardView() }.tabItem { Label("Home", systemImage: "house") }.tag(AppTab.home)
            stack(.clean) { CleanView() }.tabItem { Label("Clean", systemImage: "sparkles") }.tag(AppTab.clean)
            stack(.library) { LibraryView() }.tabItem { Label("Library", systemImage: "photo.on.rectangle") }.tag(AppTab.library)
            stack(.storage) { StorageView() }.tabItem { Label("Storage", systemImage: "internaldrive") }.tag(AppTab.storage)
            stack(.settings) { SettingsView() }.tabItem { Label("Settings", systemImage: "gearshape") }.tag(AppTab.settings)
        }
        .tint(Theme.keep)
        .sheet(isPresented: $coordinator.isDeleting) { DeletionView() }
        // Any app or web page can open such a link, so nothing happens without a yes.
        .onOpenURL { url in if let c = PairedComputer(link: url) { coordinator.openAutoBackup(); coordinator.offered = c } }
        // Last, so the sheet receives it too.
        .environment(coordinator)
    }

    private func stack<Content: View>(_ tab: AppTab, @ViewBuilder _ root: () -> Content) -> some View {
        // Stacked, not overlaid, so the bar can never cover a screen's own buttons.
        VStack(spacing: 0) {
            NavigationStack(path: coordinator.path(tab)) {
                root()
                    .navigationDestination(for: Route.self, destination: destination)
            }
            if !model.selection.isEmpty { SelectionBar() }
        }
        .animation(Motion.standard, value: model.selection.isEmpty)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .scan: ScanView()
        case .groups(let type, let kind): GroupListView(type: type, kind: kind)
        case .review(let types, let kind, let order, let id): ReviewView(types: types, kind: kind, order: order, startAt: id)
        case .screenshots: PhotoGridView(kind: .screenshots)
        case .blurry: PhotoGridView(kind: .blurry)
        case .videos(let recordings): VideosView(recordingsOnly: recordings)
        case .category(let c): PhotoGridView(kind: .category(c))
        case .skipped: PhotoGridView(kind: .skipped)
        case .googlePhotos: GooglePhotosView()
        case .privacy: PrivacyView()
        case .permissions: PermissionsView()
        case .deviceCheck: DeviceCheckView()
        case .backup: BackupView()
        case .autoBackup: AutoBackupView()
        }
    }
}
