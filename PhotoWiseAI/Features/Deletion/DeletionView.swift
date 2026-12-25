import PhotoWiseCore
import SwiftUI

/// One slim line above the tab bar while something is marked. It sits below the content, never on top of it.
struct SelectionBar: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        HStack(spacing: Space.s) {
            Button { Task { await model.clearSelection() } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondaryInk).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Clear selection")
            Text("\(model.selection.count.formatted()) marked, \(model.selectedAssets.allSatisfy(\.isFileSizeExact) ? "" : "about ")\(model.selectedBytes.fileSizeText)")
                .font(.subheadline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
            Spacer(minLength: Space.s)
            Button { coordinator.isDeleting = true } label: {
                Text("Review & delete").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 14).frame(height: 34).background(Theme.reject, in: .capsule)
                    .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityIdentifier("reviewAndDelete")
        }
        .foregroundStyle(Theme.ink)
        .padding(.leading, Space.xs).padding(.trailing, Space.m)
        .frame(height: 46)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct DeletionView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    private enum Phase {
        case checking, ready(DeletionPlan), deleting, done(DeletionReport, freeBefore: Int64?, freeAfter: Int64?), failed(String)
    }
    @State private var phase = Phase.checking
    @State private var acknowledged: Set<DeletionWarning> = []

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .checking: ProgressView("Checking your selection")
                case .ready(let plan): review(plan)
                case .deleting: ProgressView("Waiting for iOS")
                case .done(let report, let before, let after): result(report, before, after)
                case .failed(let message): EmptyState(symbol: "exclamationmark.triangle", title: tr("Nothing was deleted"), message: message, actionTitle: tr("Check again")) { Task { await check() } }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .foregroundStyle(Theme.ink)
            .navigationTitle("Delete photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(isDeleting) } }
        }
        .interactiveDismissDisabled(isDeleting)
        .task { await check() }
    }

    private var isDeleting: Bool { if case .deleting = phase { return true } else { return false } }

    private func check() async {
        phase = .checking
        acknowledged = []
        do {
            let plan = try await model.deletionManager().plan(for: model.selection)
            phase = plan.assets.isEmpty ? .failed(tr("None of the marked photos can be deleted. They may be gone already, or synced from a computer.")) : .ready(plan)
        } catch DeletionError.nothingSelected {
            dismiss()
        } catch DeletionError.noAccess {
            phase = .failed(tr("PhotoWise no longer has access to your photos. Turn it on in iOS Settings."))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func review(_ plan: DeletionPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary(plan)).font(.title2.bold())
                    Text("\(plan.sizesAreExact ? "" : "About ")\(plan.totalBytes.fileSizeText) selected").foregroundStyle(Theme.secondaryInk)
                }
                if !plan.lastCopies.isEmpty { rescue(plan) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(plan.assets) { a in
                        Button { Task { await model.toggle(a.id); await check() } } label: {
                            ContactFrame(asset: a, mark: .reject).aspectRatio(1, contentMode: .fit)
                        }
                        .accessibilityLabel(a.accessibilityText).accessibilityHint("Double tap to keep this one")
                    }
                }
                Text("Tap a photo to keep it.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                ForEach(plan.warnings, id: \.self) { w in
                    Toggle(isOn: Binding { acknowledged.contains(w) } set: { if $0 { acknowledged.insert(w) } else { acknowledged.remove(w) } }) {
                        Text(text(w)).font(.subheadline)
                    }
                    .tint(Theme.reject)
                    .padding(12)
                    .background(Theme.caution.opacity(0.12), in: .rect(cornerRadius: 12))
                }
                dropped(plan)
                Card {
                    Text("What happens next").font(.headline)
                    Text("iOS asks you to confirm. The items then move to Recently Deleted in the Photos app, where you can usually recover them for 30 days. Their space is freed after that, or when you empty the album.")
                    Text("With iCloud Photos on, they are also removed from your other Apple devices. In an iCloud Shared Library, they disappear for everyone.").fontWeight(.semibold)
                }
                .font(.subheadline)
                Button {
                    coordinator.isDeleting = false
                    coordinator.tab = .settings
                    coordinator.paths[.settings] = [.googlePhotos]
                } label: { Label("Check my Google Photos backup first", systemImage: "cloud") }
                    .buttonStyle(QuietButtonStyle())
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Delete \(plural(plan.assets.count, "item"))") { delete(plan) }
                .buttonStyle(PrimaryButtonStyle(color: Theme.reject))
                .disabled(!Set(plan.warnings).isSubset(of: acknowledged))
                .accessibilityIdentifier("confirmDelete")
                .padding(16)
                .background(.bar)
        }
    }

    /// Comes first, because this is the one mistake that Recently Deleted can't put right after 30 days.
    private func rescue(_ plan: DeletionPlan) -> some View {
        let best = plan.lastCopies.prefix(12).compactMap { id in plan.assets.first { $0.id == id } }
        return Card {
            Label("In \(plural(plan.lastCopies.count, "group")), every copy is marked", systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(Theme.reject)
            Text("Deleting them leaves you with none. Keep the best copy of each?").font(.subheadline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) { ForEach(best) { ContactFrame(asset: $0, mark: .keep).frame(width: 84, height: 84) } }
            }
            Button("Keep the best of each") { Task { await model.setSelected(false, plan.lastCopies); await check() } }
                .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("rescueCopies")
        }
    }

    private func summary(_ plan: DeletionPlan) -> String {
        [plan.photoCount > 0 ? plural(plan.photoCount, "photo") : nil, plan.videoCount > 0 ? plural(plan.videoCount, "video") : nil].compactMap { $0 }.joined(separator: " and ")
    }

    private func text(_ w: DeletionWarning) -> String {
        switch w {
        case .favorites(let n): return tr("Delete \(plural(n, "favorite")) too")
        case .hidden(let n): return tr("Delete \(plural(n, "hidden item")) too")
        case .recent(let n): return tr("Delete \(plural(n, "item")) taken in the last \(model.settings.recentDays) days, or with no date")
        case .lastCopies(let n): return tr("Delete every copy in \(plural(n, "group")). No version will be left in this library")
        }
    }

    @ViewBuilder
    private func dropped(_ plan: DeletionPlan) -> some View {
        if plan.inAlbums > 0 { Notice(symbol: "rectangle.stack", text: tr("\(plural(plan.inAlbums, "item is", "items are")) in an album you made. Other copies won’t take their place there.")) }
        if !plan.missing.isEmpty { Notice(symbol: "questionmark.folder", text: tr("\(plural(plan.missing.count, "marked item")) already gone from your library.")) }
        if !plan.notDeletable.isEmpty { Notice(symbol: "lock", text: tr("\(plural(plan.notDeletable.count, "item")) can’t be deleted here, usually because a computer synced them.")) }
        if !plan.changed.isEmpty { Notice(symbol: "pencil", text: tr("\(plural(plan.changed.count, "item")) changed since the scan, so left out. Scan again to include them.")) }
    }

    private func delete(_ plan: DeletionPlan) {
        let confirmation = DeletionConfirmation(userConfirmed: plan, acknowledging: acknowledged)
        phase = .deleting
        Task {
            let before = DeviceStorage.available
            do {
                let report = try await model.deletionManager().execute(plan, confirmation: confirmation)
                await model.finishedDeletion(report)
                phase = .done(report, freeBefore: before, freeAfter: DeviceStorage.available)
            } catch DeletionError.cancelledByUser {
                phase = .ready(plan)
            } catch let e as DeletionError where e == .warningsNotAcknowledged || e == .planChanged {
                // Something about the photos changed while this sheet was open, so show the plan again.
                await check()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func result(_ r: DeletionReport, _ before: Int64?, _ after: Int64?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    Label(r.failed.isEmpty ? "\(plural(r.deleted.count, "item")) deleted" : "\(r.deleted.count.formatted()) deleted, \(r.failed.count.formatted()) not", systemImage: r.failed.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.title3.bold()).foregroundStyle(r.failed.isEmpty ? Theme.keep : Theme.caution)
                        .accessibilityIdentifier("deletionResult")
                    Text("Confirmed with your photo library. Total size \(r.deletedBytes.fileSizeText).").font(.subheadline)
                    if let m = r.systemMessage { Text("iOS said: \(m)").font(.footnote).foregroundStyle(Theme.secondaryInk) }
                }
                Card {
                    Text("Free space on this iPhone").font(.headline)
                    if let before, let after {
                        LabeledContent("Before", value: before.fileSizeText)
                        LabeledContent("Now", value: after.fileSizeText)
                    }
                    Text("To get the space back now, open Photos, go to Recently Deleted and empty it. Check it first, because that step can’t be undone.").font(.subheadline).foregroundStyle(Theme.secondaryInk)
                }
                Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
            }
            .padding(16)
        }
    }
}

enum DeviceStorage {
    static var available: Int64? {
        try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }
    static var total: Int64? {
        (try? URL.homeDirectory.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity).flatMap { $0.map(Int64.init) }
    }
}
