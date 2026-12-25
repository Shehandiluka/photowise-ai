import PhotoWiseCore
import SwiftUI
import UIKit

/// Connects PhotoWise Backup on a computer once. After that, large videos go there by themselves.
struct AutoBackupView: View {
    static let download = URL(string: "https://github.com/Shehandiluka/photowise-ai/releases/download/photowise-latest/PhotoWise-Backup-Setup.exe")!

    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openURL) private var openURL
    @State private var isPairing = false
    @State private var couldNotPair = false
    @State private var isDisconnecting = false
    @State private var markedCount: Int?

    private var service: AutoBackupService { model.autoBackup }

    var body: some View {
        @Bindable var service = model.autoBackup
        @Bindable var coordinator = coordinator
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !model.access.canRead { AccessNeeded() } else if let c = service.computer {
                    status(c)
                    if !service.confirmed.isEmpty { afterwards(c) }
                    shortcut
                    Card { Toggle("Back up automatically", isOn: $service.isOn).font(.headline).tint(Theme.keep) }
                    Notice(symbol: "lock", text: tr("Videos of 100 MB or more go straight to your computer, encrypted, and only over Wi-Fi. Originals kept in iCloud are downloaded for this. PhotoWise never deletes anything by itself."))
                    Button("Disconnect this computer", role: .destructive) { isDisconnecting = true }.buttonStyle(QuietButtonStyle(color: Theme.reject)).accessibilityIdentifier("disconnect")
                } else {
                    connect
                }
            }
            .padding(Space.l)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Automatic backup")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Finds out what is on the computer now, without sending anything.
            if service.computer != nil, !service.isRunning { await model.backUp(searches: false, onlyLook: true) }
        }
        .onChange(of: service.isRunning) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .alert("Connect to this computer?", isPresented: Binding { coordinator.offered != nil } set: { if !$0 { coordinator.offered = nil } }, presenting: coordinator.offered) { c in
            Button("Connect") { pair(c) }
            Button("Cancel", role: .cancel) {}
        } message: { c in
            Text("Your large videos will be copied to “\(c.name)”. Go on only if you scanned the code on your own computer.")
        }
        .confirmationDialog("Disconnect this computer?", isPresented: $isDisconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { service.disconnect() }
        } message: { Text("Videos that are already on it stay there.") }
    }

    private func pair(_ c: PairedComputer) {
        isPairing = true
        couldNotPair = false
        Task {
            let ok = await service.pair(c)
            isPairing = false
            couldNotPair = !ok
            if ok { await model.backUp(searches: false, onlyLook: true) }
        }
    }

    // MARK: Before a computer is connected

    private var connect: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if isPairing {
                Card { HStack(spacing: Space.m) { ProgressView(); Text("Connecting. If iOS asks about your local network, tap Allow.").font(.body) } }
            } else if couldNotPair {
                Notice(symbol: "exclamationmark.triangle", text: tr("The computer didn’t answer. Check that both are on the same Wi-Fi, that PhotoWise Backup is allowed in Windows Firewall, and that Local Network is on for PhotoWise in the iPhone’s Settings. Then scan a new code."))
            }
            Text("Set this up once. From then on your large videos are copied to your computer whenever this iPhone joins your Wi-Fi.").font(.body)
            Card {
                step("1", tr("On your Windows computer, download PhotoWise Backup and open it."))
                ShareLink(item: Self.download) { Label("Send the download link", systemImage: "square.and.arrow.up") }.buttonStyle(QuietButtonStyle())
                Divider()
                step("2", tr("Put this iPhone and the computer on the same Wi-Fi."))
                Divider()
                step("3", tr("On the computer, choose Connect an iPhone. Point the iPhone’s Camera at the code and tap the link."))
            }
        }
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(n).font(.headline.monospacedDigit()).foregroundStyle(Theme.onAccent).frame(width: 26, height: 26).background(Theme.keep, in: .circle)
            Text(text).font(.body).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Connected

    private func status(_ c: PairedComputer) -> some View {
        Card {
            HStack(spacing: Space.m) {
                IconTile(symbol: "desktopcomputer", color: Theme.video)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).font(.headline).lineLimit(1)
                    Text(headline).font(.subheadline).foregroundStyle(Theme.secondaryInk).accessibilityIdentifier("autoBackupState")
                }
                Spacer(minLength: 0)
            }
            if case .sending(let p) = service.state, p.videos > 0 {
                Text("\(p.bytesDone.fileSizeText) of \(p.bytes.fileSizeText)").font(.figure).lineLimit(1).minimumScaleFactor(0.5)
                ProgressView(value: p.fraction).tint(Theme.keep)
            }
            if !service.isRunning, let s = service.last {
                if let stop = s.stop { Notice(symbol: "exclamationmark.triangle", text: reason(stop)) }
                if s.failed > 0 { Text("Couldn’t be read or sent, and will be tried again: \(plural(s.failed, "video")).").font(.subheadline) }
                if s.moved > 0 { Text("Moved or deleted on the computer after they were saved, and not sent again: \(plural(s.moved, "video")).").font(.subheadline) }
                if s.onComputer + s.waiting > 0 || s.sent > 0 { Text("Last checked \(s.date.formatted(.relative(presentation: .named)))").font(.footnote).foregroundStyle(Theme.secondaryInk) }
            }
            if service.isRunning {
                Button("Stop") { service.stop() }.buttonStyle(QuietButtonStyle())
            } else {
                Button("Back up now") { Task { await model.backUp(searches: true) } }.buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("backUpNow")
            }
        }
    }

    private var headline: String {
        switch service.state {
        case .looking: return tr("Looking for the computer")
        case .sending(let p): return p.videos == 0 ? tr("Checking what is there") : tr("Sending \(plural(p.videos, "video"))")
        case .idle:
            guard let s = service.last else { return tr("Connected") }
            if !s.found { return tr("The computer didn’t answer.") }
            return s.waiting == 0 ? tr("All large videos are on the computer.") : tr("\(plural(s.waiting, "video")) still to send.")
        }
    }

    private func reason(_ stop: AutoBackupResult.Stop) -> String {
        switch stop {
        case .lost: return tr("The connection was lost. The next backup goes on from there.")
        case .interrupted: return tr("The backup was stopped. The next one goes on from there.")
        case .computerFull: return tr("The disk on the computer is full.")
        case .folderMissing: return tr("The backup folder on the computer can’t be reached. If it is on another disk, plug that in.")
        case .phoneFull: return tr("Some videos are only in iCloud, and this iPhone has no room to download them.")
        }
    }

    /// The computer has read these back and compared them, so this can say more than after a copy through the browser.
    private func afterwards(_ c: PairedComputer) -> some View {
        Card {
            Text("Want to free the space?").font(.headline)
            Text("On “\(c.name)”: \(plural(service.confirmed.count, "video")). It read each file back and found it identical to the one here. That is one copy on one disk, so keep another of what matters most.").font(.subheadline)
            if let markedCount {
                Label(markedCount == 0 ? "Nothing was marked. Favorites and recent videos are left out." : "Marked. Nothing is deleted until you confirm it.", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Theme.keep)
            } else {
                Button("Mark them for deletion") { mark() }.buttonStyle(QuietButtonStyle(color: Theme.reject)).accessibilityIdentifier("markBackedUp")
            }
        }
    }

    private func mark() {
        Task {
            do {
                // Favorites, hidden and recent items are never marked in bulk.
                let ids = try await model.index.assets(Array(service.confirmed)).filter { model.settings.policy.protections(for: $0).isEmpty }.map(\.id)
                await model.setSelected(true, ids)
                markedCount = ids.count
            } catch { model.report(error) }
        }
    }

    private var shortcut: some View {
        Card {
            if let d = service.lastFromShortcuts {
                Label("Starts by itself. Shortcuts last started it \(d.formatted(.relative(presentation: .named))).", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Theme.keep)
            }
            DisclosureGroup(isExpanded: $showsSteps) {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("iOS doesn’t let an app start itself when the iPhone joins a Wi-Fi. A Shortcuts automation can. You set it up once.").font(.subheadline)
                    step("1", tr("Open Shortcuts, tap Automation, then the plus sign."))
                    step("2", tr("Choose Wi-Fi, then your home network."))
                    step("3", tr("Choose Run Immediately, then Next."))
                    step("4", tr("Search for PhotoWise and choose Back up large videos."))
                    Button("Open Shortcuts") { openURL(URL(string: "shortcuts://")!) }.buttonStyle(PrimaryButtonStyle())
                    if #unavailable(iOS 27.0) {
                        Text("On this version of iOS each start gives about half a minute, so a long video may take several. With PhotoWise open, it all goes at once.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                    }
                }
                .padding(.top, Space.m)
            } label: { Text("Start when I join my Wi-Fi").font(.headline).foregroundStyle(Theme.ink) }
            .tint(Theme.keep)
            .onAppear { if !didOpenSteps { didOpenSteps = true; showsSteps = service.lastFromShortcuts == nil } }
        }
    }
    @State private var showsSteps = false
    @State private var didOpenSteps = false
}
