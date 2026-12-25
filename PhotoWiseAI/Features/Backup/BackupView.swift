import PhotoWiseCore
import SwiftUI

/// Copies photos and videos to a computer's browser over Wi-Fi. Nothing has to be installed there.
struct BackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var phase
    @State private var service = BackupService()
    @State private var hasMarked = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                AutoBackupLink()
                if !model.access.canRead { AccessNeeded() } else if !model.hasScanned { ScanCard() } else {
                    if let p = service.problem { Notice(symbol: "exclamationmark.triangle", text: p) }
                    if service.progress.itemsTotal > 0 { transfer } else { steps }
                    if !service.sentIDs.isEmpty, !service.progress.isSending { afterwards }
                    Notice(symbol: "iphone", text: tr("Keep this screen open while copying. iOS stops the copy when you leave PhotoWise or lock the phone."))
                    Notice(symbol: "wifi", text: tr("The files go straight from this iPhone to your computer, not over the internet. The connection isn’t encrypted, so use your own Wi-Fi and not a public one."))
                }
            }
            .padding(Space.l)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Copy to a computer")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.access.canRead, model.hasScanned { await service.start(index: model.index, language: AppLanguage.current) } }
        .onDisappear { service.stop() }
        .onChange(of: phase) { _, new in
            if new == .active { service.becameActive() } else if new == .background { service.enteredBackground() }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Card {
                step("1", tr("Connect your computer to the same Wi-Fi as this iPhone."))
                Divider()
                step("2", tr("Open a browser on the computer and type this address"))
                if let address = service.address {
                    Text(address.replacingOccurrences(of: "http://", with: "")).font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.5).textSelection(.enabled).accessibilityIdentifier("backupAddress")
                    ShareLink(item: address) { Label("Send the address", systemImage: "square.and.arrow.up") }.buttonStyle(QuietButtonStyle())
                } else {
                    Text("This iPhone isn’t on Wi-Fi. Connect it, or turn on Personal Hotspot and connect the computer to that.").font(.subheadline).foregroundStyle(Theme.caution)
                }
                Divider()
                step("3", tr("Type this code there"))
                Text(service.code.prefix(3) + " " + service.code.suffix(3)).font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .accessibilityLabel(service.code.map(String.init).joined(separator: " ")).accessibilityIdentifier("backupCode")
            }
            if service.progress.isConnected {
                Notice(symbol: "checkmark.circle", text: tr("Connected. Choose what to copy on the computer."), color: Theme.keep)
            }
        }
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(n).font(.headline.monospacedDigit()).foregroundStyle(Theme.onAccent).frame(width: 26, height: 26).background(Theme.keep, in: .circle)
            Text(text).font(.body)
        }
        .accessibilityElement(children: .combine)
    }

    private var transfer: some View {
        let p = service.progress
        return Card {
            Text(p.isSending ? "Copying to your computer" : p.itemsSent + p.failures >= p.itemsTotal ? "Copy finished" : "Waiting for the computer").font(.headline)
            Text("\(p.bytesSent.fileSizeText) of \(p.bytesTotal.fileSizeText)").font(.figure).lineLimit(1).minimumScaleFactor(0.5)
            ProgressView(value: min(1, Double(p.bytesSent) / Double(max(p.bytesTotal, 1)))).tint(Theme.keep)
            Text("\(plural(p.itemsTotal, "item")) chosen on the computer").font(.subheadline).foregroundStyle(Theme.secondaryInk)
            if p.failures > 0 { Notice(symbol: "icloud.slash", text: tr("\(plural(p.failures, "item")) couldn’t be read and stayed on the phone. A list is in the ZIP file.")) }
        }
        .accessibilityIdentifier("backupProgress")
    }

    /// Sent is not the same as saved, so this never marks anything by itself.
    private var afterwards: some View {
        Card {
            Text("Want to free the space?").font(.headline)
            Text("First open the files on the computer and check that they play. PhotoWise knows that they were sent, not that they were saved.").font(.subheadline)
            if hasMarked {
                Label("Marked. Nothing is deleted until you confirm it.", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Theme.keep)
            } else {
                Button("I checked. Mark \(plural(service.sentIDs.count, "item")) for deletion") { mark() }.buttonStyle(QuietButtonStyle(color: Theme.reject)).accessibilityIdentifier("markSent")
            }
        }
    }

    private func mark() {
        Task {
            do {
                // Favorites, hidden and recent items are never marked in bulk.
                let ids = try await model.index.assets(Array(service.sentIDs)).filter { model.settings.policy.protections(for: $0).isEmpty }.map(\.id)
                await model.setSelected(true, ids)
                hasMarked = true
            } catch { model.report(error) }
        }
    }
}

/// The way in from other screens.
struct BackupLink: View {
    var body: some View {
        NavigationLink(value: Route.backup) {
            Card {
                HStack(spacing: Space.m) {
                    IconTile(symbol: "laptopcomputer.and.arrow.down", color: Theme.video)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Copy to a computer").font(.headline)
                        Text("Large videos or anything else, over Wi-Fi").font(.footnote).foregroundStyle(Theme.secondaryInk)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondaryInk)
                }
            }
        }
        .buttonStyle(.plain).accessibilityIdentifier("backupLink")
    }
}

struct AutoBackupLink: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationLink(value: Route.autoBackup) {
            Card {
                HStack(spacing: Space.m) {
                    IconTile(symbol: "arrow.triangle.2.circlepath", color: Theme.keep)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Automatic backup").font(.headline)
                        Text(model.autoBackup.computer.map { tr("Large videos go to \($0.name)") } ?? tr("Large videos, whenever you join your Wi-Fi")).font(.footnote).foregroundStyle(Theme.secondaryInk)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondaryInk)
                }
            }
        }
        .buttonStyle(.plain).accessibilityIdentifier("autoBackupLink")
    }
}
