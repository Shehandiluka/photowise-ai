import PhotoWiseCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var isErasing = false
    @State private var isAllowingCellular = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Similar photos", selection: $settings.similarity) { ForEach(SimilarityLevel.allCases) { Text($0.title).tag($0) } }
                    .onChange(of: settings.similarity) { model.regroup() }
                    .disabled(model.isScanning)
            } header: { Text("Matching") } footer: { Text(settings.similarity.explanation + " Exact and near duplicates are not affected much.") }

            Section {
                Picker("Protect recent photos", selection: $settings.recentDays) { ForEach([7, 14, 30, 90], id: \.self) { Text("\($0) days").tag($0) } }
                    .onChange(of: settings.recentDays) { Task { await model.refresh() } }
            } footer: { Text("PhotoWise never marks recent photos, favorites or hidden photos by itself. You can still mark them.") }

            Section {
                Picker("Load previews from iCloud", selection: Binding { settings.cloudPreviews } set: { new in
                    if new == .always { isAllowingCellular = true } else { settings.cloudPreviews = new }
                }) { ForEach(CloudPreviews.allCases) { Text($0.title).tag($0) } }
            } header: { Text("iCloud Photos") } footer: { Text("When the sharp version of a photo is only in iCloud, Photos can fetch a preview for you. PhotoWise asks for previews, not originals, and never signs in to iCloud itself. Tapping “Load from iCloud” always works.") }

            Section {
                Toggle("Sort photos into categories", isOn: $settings.classifyPhotos)
                Toggle("Scan while charging", isOn: $settings.scanInBackground)
            } header: { Text("Scanning") } footer: { Text("Categories apply to photos scanned from now on. iOS decides when a background scan runs.") }

            Section {
                NavigationLink("Google Photos Assistant", value: Route.googlePhotos)
                NavigationLink(value: Route.permissions) { LabeledContent("Photo access", value: accessName) }
                NavigationLink("Privacy", value: Route.privacy)
                NavigationLink("Device check", value: Route.deviceCheck)
            }

            Section {
                Button("Erase PhotoWise’s index", role: .destructive) { isErasing = true }
            } footer: { Text("Forgets the scan, your corrections and your marks. Your photos are not touched.") }

            Section {
                LabeledContent("Version", value: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                LabeledContent("Made by", value: "Swift Labs")
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .tint(Theme.keep)
        .navigationTitle("Settings")
        .confirmationDialog("Erase the index?", isPresented: $isErasing, titleVisibility: .visible) {
            Button("Erase index", role: .destructive) { Task { await model.eraseIndex() } }
        } message: { Text("You’ll need to scan again. Your photos stay exactly as they are.") }
        .confirmationDialog("Use mobile data for previews?", isPresented: $isAllowingCellular, titleVisibility: .visible) {
            Button("Use mobile data") { settings.cloudPreviews = .always }
        } message: { Text("A scan of a large library can load thousands of previews.") }
    }

    private var accessName: String {
        switch model.access {
        case .full: return "Full"
        case .limited: return "Limited"
        case .notDetermined: return "Not asked yet"
        case .denied, .restricted: return "Off"
        }
    }

    private func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}

/// Shown wherever photos are needed but not available.
struct AccessNeeded: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var body: some View {
        Card {
            Text("PhotoWise can’t see your photos").font(.headline)
            Text(model.access == .restricted ? "Photo access is blocked on this iPhone, for example by Screen Time." : "Allow access so PhotoWise can look for copies and clutter. Everything stays on this iPhone.")
                .font(.subheadline).foregroundStyle(Theme.secondaryInk)
            if model.access == .notDetermined {
                Button("Choose photo access") { Task { await model.requestAccess() } }.buttonStyle(PrimaryButtonStyle())
            } else if model.access == .denied {
                Button("Open iOS Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(PrimaryButtonStyle())
            }
        }
        .foregroundStyle(Theme.ink)
    }
}
