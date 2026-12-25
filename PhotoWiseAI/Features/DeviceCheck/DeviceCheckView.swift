import PhotoWiseCore
import SwiftUI

struct DeviceCheckView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var limit = 1000
    @State private var progress: ScanProgress?
    @State private var task: Task<Void, Never>?
    @State private var problem: String?
    @State private var isAdding = false
    @State private var added = false
    @AppStorage("lastDeviceCheck") private var report = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                speed
                if !report.isEmpty { result }
                testPhotos
                if let problem { Notice(symbol: "exclamationmark.triangle", text: problem) }
            }
            .padding(16)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Device check")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { task?.cancel() }
    }

    private var speed: some View {
        Card {
            Text("Measure a scan").font(.headline)
            Text("Scans into a temporary index and measures time, memory, heat and battery. Your photos and results stay as they are.").font(.subheadline).foregroundStyle(Theme.secondaryInk)
            if task == nil {
                Picker("Items", selection: $limit) {
                    Text("1,000").tag(1000)
                    Text("10,000").tag(10_000)
                    Text("All").tag(Int.max)
                }
                .pickerStyle(.segmented)
                Button("Start") { start() }.buttonStyle(PrimaryButtonStyle()).disabled(!model.canRunDeviceCheck).accessibilityIdentifier("startCheck")
                if !model.canRunDeviceCheck { Text("Needs photo access, and no scan running.").font(.footnote).foregroundStyle(Theme.secondaryInk) }
                Text("For battery figures, unplug the phone. Keep PhotoWise on screen until it finishes.").font(.footnote).foregroundStyle(Theme.secondaryInk)
            } else {
                let p = progress ?? ScanProgress()
                ProgressView(value: p.fraction).tint(Theme.keep)
                Text("\((p.analyzed + p.skipped).formatted()) of \(p.discovered.formatted())").font(.subheadline.monospacedDigit())
                Button("Stop") { task?.cancel() }.buttonStyle(QuietButtonStyle(color: Theme.reject))
            }
        }
    }

    private var result: some View {
        Card {
            Text("Last result").font(.headline)
            Text(report).font(.caption.monospaced()).textSelection(.enabled).accessibilityIdentifier("checkReport")
            ShareLink(item: report) { Label("Share result", systemImage: "square.and.arrow.up") }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            Text("Only the numbers above are shared. No photos, names or places.").font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }

    private var testPhotos: some View {
        Card {
            Text("Try deleting safely").font(.headline)
            Text("Adds \(TestPhotos.count) drawn pictures dated January 2020, in an album called \(TestPhotos.albumName). They include identical pairs, a favorite, a small copy, a burst and a blurry one. Scan, then practice on these.")
                .font(.subheadline).foregroundStyle(Theme.secondaryInk)
            Button(added ? "Added. Scan your library next" : "Add test photos") { add() }
                .buttonStyle(QuietButtonStyle(color: Theme.keep)).disabled(isAdding || added || !model.access.canRead).accessibilityIdentifier("addTestPhotos")
            Text("With iCloud Photos on, they sync to your other devices until you delete them.").font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }

    private func start() {
        problem = nil
        report = ""
        progress = nil
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task(priority: .utility) {
            do {
                report = try await DeviceCheck.run(limit: limit, settings: settings) { p in Task { @MainActor in progress = p } }
            } catch is CancellationError {
                problem = tr("Check stopped.")
            } catch { problem = tr("The check failed: \(error.localizedDescription)") }
            UIApplication.shared.isIdleTimerDisabled = false
            task = nil
        }
    }

    private func add() {
        isAdding = true
        problem = nil
        Task {
            do { try await TestPhotos.add(); added = true } catch { problem = tr("The test photos could not be added: \(error.localizedDescription)") }
            isAdding = false
        }
    }
}
