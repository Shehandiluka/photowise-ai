import Observation
import PhotoWiseCore
import SwiftUI

@MainActor @Observable
final class ReviewQueue {
    private(set) var groups: [ReviewGroup] = []
    private(set) var position = 0
    private(set) var isLoaded = false
    private static let page = 500
    @ObservationIgnored private var types: [GroupType] = []
    @ObservationIgnored private var kind: MediaKind?
    @ObservationIgnored private var order = GroupOrder.savings
    var current: ReviewGroup? { groups.indices.contains(position) ? groups[position] : nil }

    func load(_ types: [GroupType], kind: MediaKind?, order: GroupOrder, startAt: String?, from index: PhotoIndex) async throws {
        guard !isLoaded else { return }
        (self.types, self.kind, self.order) = (types, kind, order)
        for type in types { groups += try await index.reviewGroups(type, kind: kind, order: order, limit: Self.page) }
        if let startAt {
            if let i = groups.firstIndex(where: { $0.id == startAt }) {
                position = i
            } else if let type = types.first, let g = try await index.reviewGroups(type, kind: kind, includeReviewed: true, limit: 20_000).first(where: { $0.id == startAt }) {
                groups.insert(g, at: 0)
            }
        }
        isLoaded = true
    }

    /// Drops photos that have since been deleted, so a group never offers something that is gone.
    func reconcile(with index: PhotoIndex) async throws {
        guard isLoaded else { return }
        let id = current?.id
        var kept: [ReviewGroup] = []
        for var g in groups {
            let live = Set(try await index.assets(g.items.map(\.id)).map(\.id))
            g.items.removeAll { !live.contains($0.id) }
            if g.items.count > 1 { kept.append(g) }
        }
        groups = kept
        position = kept.firstIndex { $0.id == id } ?? min(position, kept.count)
    }

    /// Fetches the next page once this one is used up. Reviewed groups no longer match the query, skipped ones are filtered here.
    func loadMoreIfNeeded(from index: PhotoIndex) async throws {
        guard isLoaded, current == nil else { return }
        let seen = Set(groups.map(\.id))
        for type in types {
            let fresh = try await index.reviewGroups(type, kind: kind, order: order, limit: Self.page + seen.count).filter { !seen.contains($0.id) }
            if !fresh.isEmpty { groups += fresh.prefix(Self.page); return }
        }
    }

    func next() { position = min(position + 1, groups.count) }
    func back() { position = max(position - 1, 0) }
}

struct ReviewView: View {
    let types: [GroupType]
    let kind: MediaKind?
    let order: GroupOrder
    let startAt: String?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var queue = ReviewQueue()
    @State private var comparing: ReviewGroup?
    @State private var note: String?

    var body: some View {
        Group {
            if let group = queue.current {
                content(group)
            } else if queue.isLoaded {
                EmptyState(symbol: "checkmark.circle", title: tr("That’s all of them"), message: model.selection.isEmpty ? tr("Every group here has a decision.") : tr("Check what you marked below, then delete when you’re ready."), actionTitle: tr("Done")) { dismiss() }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle(queue.current.map { title($0) } ?? tr("Smart Review"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Previous group", systemImage: "chevron.up") { move(queue.back) }.disabled(queue.position == 0)
                Button("Next group", systemImage: "chevron.down") { move(queue.next) }.disabled(queue.current == nil)
            }
        }
        .task {
            do { try await queue.load(types, kind: kind, order: order, startAt: startAt, from: model.index) } catch { model.report(error) }
        }
        .onChange(of: model.revision) {
            Task { do { try await queue.reconcile(with: model.index) } catch { model.report(error) } }
        }
        .onChange(of: queue.position) {
            Task { do { try await queue.loadMoreIfNeeded(from: model.index) } catch { model.report(error) } }
        }
        .fullScreenCover(item: $comparing) { CompareView(group: $0) }
    }

    private func title(_ g: ReviewGroup) -> String {
        guard g.group.kind == .video else { return trCore(g.group.type.title) }
        return g.group.type.countsAsDuplicate ? tr("Duplicate videos") : tr("Similar videos")
    }

    private func move(_ step: () -> Void) {
        note = nil
        withAnimation(Motion.standard) { step() }
    }

    private func content(_ g: ReviewGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack {
                    ConfidenceTag(level: g.group.level)
                    Spacer()
                    Text("\((queue.position + 1).formatted()) of \(queue.groups.count.formatted())").font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
                }
                pictures(g)
                Button { comparing = g } label: { Label("Compare up close", systemImage: "arrow.up.left.and.arrow.down.right") }.buttonStyle(QuietButtonStyle())
                if g.group.level < .high { Notice(symbol: "hand.tap", text: tr("PhotoWise isn’t sure about this one. Tap each photo you want to delete.")) }
                if g.group.type.countsAsDuplicate, g.items.allSatisfy({ model.isSelected($0.id) }) {
                    Notice(symbol: "exclamationmark.triangle", text: tr("All of them are marked. None would be left in your library."), color: Theme.reject)
                    if let keep = g.group.recommendedKeepIdentifier { Button("Keep the best one") { Task { await model.setSelected(false, [keep]) } }.buttonStyle(QuietButtonStyle(color: Theme.keep)) }
                }
                if let note { Notice(symbol: "shield", text: note, color: Theme.keep) }
                if g.group.kind == .video { FrameComparison(items: g.items) }
                why(g)
                if g.group.type == .near, g.group.level != .identical, g.items.allSatisfy({ $0.asset.fileSize == g.items[0].asset.fileSize }) { OriginalsCheck(group: g) }
                if g.group.type == .near, g.items.contains(where: \.asset.isScreenshot) {
                    Notice(symbol: "text.magnifyingglass", text: tr("Screenshots can look the same and still contain different text. Compare them first."))
                }
            }
            .padding(Space.l)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions(g) }
        .id(g.id)
        .transition(.opacity)
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    /// Always side by side, in the pictures' own shape, so a pair is on screen together. "Compare up close" shows them larger.
    private func pictures(_ g: ReviewGroup) -> some View {
        let shape = min(2.2, max(0.5, g.items.map(\.asset.aspectRatio).filter { $0 > 0 }.min() ?? 1))
        let column = GridItem(.flexible(), spacing: Space.s, alignment: .top)
        return LazyVGrid(columns: [column, column], spacing: Space.l) {
            ForEach(g.items) { ReviewCell(item: $0, group: g, shape: shape) }
        }
    }

    private func why(_ g: ReviewGroup) -> some View {
        Card(spacing: Space.s) {
            Text(trCore(g.group.level.title)).font(.headline)
            Text(trCore(g.group.level.explanation(for: g.group.type, isVideo: g.group.kind == .video))).font(.subheadline).foregroundStyle(Theme.secondaryInk)
            if g.recommended != nil, !g.group.reasons.isEmpty {
                Divider().padding(.vertical, Space.xs)
                Label("Why the ringed one", systemImage: "circle.dashed").font(.headline).foregroundStyle(Theme.keep)
                ForEach(g.group.reasons, id: \.self) { Text(trReason($0)).font(.subheadline) }
                if !g.group.type.countsAsDuplicate {
                    Text("This is about technical quality. Only you know which moment matters.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
            }
        }
    }

    private func actions(_ g: ReviewGroup) -> some View {
        HStack(spacing: Space.m) {
            Button("Keep all") {
                decide(g) { await model.setSelected(false, g.items.map(\.id)) }
            }
            .buttonStyle(QuietButtonStyle())
            if g.items.contains(where: { model.isSelected($0.id) }) {
                Button("Done, next") { decide(g) {} }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            } else if g.group.level < .high {
                // Not sure enough to mark several photos with one tap.
                Button("Skip for now") { move(queue.next) }.buttonStyle(QuietButtonStyle())
            } else {
                Button("Keep recommended") { keepRecommended(g) }.buttonStyle(QuietButtonStyle(color: Theme.keep)).disabled(g.recommended == nil)
            }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        .background(Theme.background)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
    }

    private func decide(_ g: ReviewGroup, _ change: @escaping () async -> Void) {
        Task {
            await change()
            do { try await model.index.markReviewed(g.id) } catch { model.report(error) }
            move(queue.next)
        }
    }

    /// Marks the rest, then stays on the group so the marks can be seen before moving on.
    private func keepRecommended(_ g: ReviewGroup) {
        let ids = model.settings.policy.suggestedSelection(in: g)
        let left = g.items.count - 1 - ids.count
        Task {
            await model.setSelected(true, ids)
            note = left == 0 ? nil : left == 1 ? tr("One item was left unmarked because it is a favorite, hidden or recent. Tap it to mark it yourself.")
                : tr("\(left) items were left unmarked because they are favorites, hidden or recent. Tap them to mark them yourself.")
        }
    }
}

private struct ReviewCell: View {
    let item: ReviewItem
    let group: ReviewGroup
    let shape: Double
    @Environment(AppModel.self) private var model

    private var isRejected: Bool { model.isSelected(item.id) }
    private var isRecommended: Bool { item.id == group.group.recommendedKeepIdentifier }

    var body: some View {
        Button {
            Task { await model.toggle(item.id) }
        } label: {
            VStack(alignment: .leading, spacing: Space.s) {
                AssetPicture(asset: item.asset, level: .review, fills: false)
                    .aspectRatio(shape, contentMode: .fit)
                    .background(Theme.sunken)
                    .overlay { if isRejected { Color.black.opacity(0.35) } }
                    .overlay { PencilOverlay(mark: isRejected ? .reject : isRecommended ? .keep : .none).aspectRatio(1, contentMode: .fit) }
                    .overlay(alignment: .bottomLeading) { AssetBadges(asset: item.asset).padding(Space.s) }
                    .clipShape(.rect(cornerRadius: Radius.photo))
                facts
            }
            .animation(Motion.quick, value: isRejected)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenName)
        .accessibilityValue(isRejected ? "Marked for deletion" : "Not marked")
        .accessibilityHint(isRejected ? "Double tap to unmark" : "Double tap to mark for deletion")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("reviewCell")
    }

    private var spokenName: String {
        let name = "\(item.asset.accessibilityText), \(item.asset.dimensionsText)"
        return isRecommended ? "\(name), \(tr("recommended to keep"))" : name
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.asset.sizeText).font(.subheadline.weight(.semibold).monospacedDigit())
                if item.asset.isFavorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.reject) }
                if item.asset.isCloudOnly == true { Image(systemName: "icloud").font(.caption).foregroundStyle(Theme.secondaryInk) }
                Spacer(minLength: 0)
                Text(isRejected ? tr("Delete") : isRecommended ? tr("Keep") : "").font(.caption.weight(.bold)).foregroundStyle(isRejected ? Theme.reject : Theme.keep)
            }
            Group {
                Text(item.asset.kind == .video ? "\(item.asset.dimensionsText), \(item.asset.durationText)" : item.asset.dimensionsText)
                Text(item.asset.dateText)
                if let q = item.quality, !group.group.type.countsAsDuplicate {
                    Text("Sharpness \(q.sharpness.map { "\($0)" } ?? tr("not judged")), exposure \(q.exposure)")
                }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The same moments of each video, one row per video, so different clips with the same opening are easy to tell apart.
private struct FrameComparison: View {
    let items: [ReviewItem]
    @State private var frames: [String: [UIImage]] = [:]
    @State private var missing = false
    @State private var isLoading = true
    @State private var download = 0

    var body: some View {
        Card(spacing: Space.s) {
            Text("Through the video").font(.headline)
            ForEach(items.prefix(6)) { item in
                if let f = frames[item.id] {
                    HStack(spacing: 2) {
                        ForEach(f.indices, id: \.self) { i in
                            Color.clear.aspectRatio(0.9, contentMode: .fit).overlay { Image(uiImage: f[i]).resizable().interpolation(.high).scaledToFill() }.clipped()
                        }
                    }
                    .clipShape(.rect(cornerRadius: Radius.photo))
                    .accessibilityElement().accessibilityLabel("\(f.count) frames of the video from \(item.asset.dateText)")
                }
            }
            if isLoading { ProgressView().frame(maxWidth: .infinity) } else if missing {
                Text("Some of these videos are in iCloud, so their frames can’t be shown yet.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                Button("Load frames from iCloud") { download += 1 }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            }
        }
        .task(id: download) {
            isLoading = true
            missing = false
            for item in items.prefix(6) where frames[item.id] == nil {
                if let f = await AssetImages.shared.frames(for: item.asset, edge: 360, allowNetwork: download > 0) { frames[item.id] = f } else { missing = true }
                if Task.isCancelled { return }
            }
            isLoading = false
        }
    }
}

/// Settles whether files that look like copies really are, by comparing every byte. Downloads only on request.
private struct OriginalsCheck: View {
    let group: ReviewGroup
    @State private var task: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var result: String?
    @State private var isSame = false

    var body: some View {
        Card(spacing: Space.s) {
            Text("Compare the originals").font(.headline)
            if let result {
                Label(result, systemImage: isSame ? "checkmark.circle" : "exclamationmark.circle").font(.subheadline).foregroundStyle(isSame ? Theme.keep : Theme.caution)
            } else {
                Text("Reads every byte to see if these files are identical. Originals kept in iCloud are downloaded for this, \(group.items.reduce(Int64(0)) { $0 + $1.asset.fileSize }.fileSizeText) at most.")
                    .font(.subheadline).foregroundStyle(Theme.secondaryInk)
            }
            if task != nil {
                ProgressView(value: progress).tint(Theme.keep)
                Button("Cancel") { task?.cancel() }.buttonStyle(QuietButtonStyle())
            } else if result == nil || !isSame {
                Button(result == nil ? "Compare originals" : "Compare again") { start() }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            }
        }
        .onDisappear { task?.cancel() }
    }

    private func start() {
        progress = 0
        result = nil
        let ids = group.items.map(\.id)
        task = Task {
            var hashes: [String] = []
            do {
                for (n, id) in ids.enumerated() {
                    let share = Double(ids.count)
                    guard let h = try await OriginalFile.digest(of: id, allowNetwork: true, progress: { p in Task { @MainActor in progress = max(progress, (Double(n) + p) / share) } }) else { break }
                    hashes.append(h)
                    progress = Double(n + 1) / share
                }
                isSame = hashes.count == ids.count && Set(hashes).count == 1
                result = hashes.count < ids.count ? tr("An original could not be read. Check your connection and try again.")
                    : isSame ? tr("Identical. Every byte is the same.") : tr("Not identical. At least one file differs.")
            } catch {}
            task = nil
        }
    }
}
