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
    var current: ReviewGroup? { groups.indices.contains(position) ? groups[position] : nil }

    func load(_ types: [GroupType], startAt: String?, from index: PhotoIndex) async throws {
        guard !isLoaded else { return }
        self.types = types
        for type in types { groups += try await index.reviewGroups(type, limit: Self.page) }
        if let startAt {
            if let i = groups.firstIndex(where: { $0.id == startAt }) {
                position = i
            } else if let type = types.first, let g = try await index.reviewGroups(type, includeReviewed: true, limit: 5000).first(where: { $0.id == startAt }) {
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
            let fresh = try await index.reviewGroups(type, limit: Self.page + seen.count).filter { !seen.contains($0.id) }
            if !fresh.isEmpty { groups += fresh.prefix(Self.page); return }
        }
    }

    func next() { position = min(position + 1, groups.count) }
    func back() { position = max(position - 1, 0) }
}

struct ReviewView: View {
    let types: [GroupType]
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
                EmptyState(symbol: "checkmark.circle", title: "That’s all of them", message: model.selection.isEmpty ? "Every group here has a decision." : "Check your selection below, then delete when you’re ready.", actionTitle: "Done") { dismiss() }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle(queue.current.map { $0.group.type.title } ?? "Smart Review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Previous group", systemImage: "chevron.up") { move(queue.back) }.disabled(queue.position == 0)
                Button("Next group", systemImage: "chevron.down") { move(queue.next) }.disabled(queue.current == nil)
            }
        }
        .task {
            do { try await queue.load(types, startAt: startAt, from: model.index) } catch { model.report(error) }
        }
        .onChange(of: model.revision) {
            Task { do { try await queue.reconcile(with: model.index) } catch { model.report(error) } }
        }
        .onChange(of: queue.position) {
            Task { do { try await queue.loadMoreIfNeeded(from: model.index) } catch { model.report(error) } }
        }
        .fullScreenCover(item: $comparing) { CompareView(group: $0) }
    }

    private func move(_ step: () -> Void) {
        note = nil
        withAnimation(.snappy) { step() }
    }

    private func content(_ g: ReviewGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Group \((queue.position + 1).formatted()) of \(queue.groups.count.formatted())")
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 14) {
                    ForEach(g.items) { item in ReviewCell(item: item, group: g) }
                }
                Button {
                    comparing = g
                } label: { Label("Compare up close", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(QuietButtonStyle())
                why(g)
                if g.group.type == .near, g.items.contains(where: \.asset.isScreenshot) {
                    Notice(symbol: "text.magnifyingglass", text: "Screenshots can look the same and still contain different text. Compare them first.")
                }
                if let note { Notice(symbol: "shield", text: note, color: Theme.keep) }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) { actions(g) }
        .id(g.id)
        .transition(.opacity)
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    @ViewBuilder
    private func why(_ g: ReviewGroup) -> some View {
        if g.recommended != nil, !g.group.reasons.isEmpty {
            Card {
                Label("Why the ringed one", systemImage: "circle.dashed").font(.headline).foregroundStyle(Theme.keep)
                ForEach(g.group.reasons, id: \.self) { Text($0).font(.subheadline) }
                if !g.group.type.countsAsDuplicate {
                    Text("This is about technical quality. Only you know which moment matters.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
            }
        }
    }

    private func actions(_ g: ReviewGroup) -> some View {
        HStack(spacing: 10) {
            Button("Keep all") {
                decide(g) { await model.setSelected(false, g.items.map(\.id)) }
            }
            .buttonStyle(QuietButtonStyle())
            if g.items.contains(where: { model.isSelected($0.id) }) {
                Button("Done, next") { decide(g) {} }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            } else {
                Button("Keep recommended") { keepRecommended(g) }.buttonStyle(QuietButtonStyle(color: Theme.keep)).disabled(g.recommended == nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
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
            note = left > 0 ? "\(plural(left, "photo")) left unmarked because \(left == 1 ? "it is a favorite, hidden or recent" : "they are favorites, hidden or recent"). Tap to mark \(left == 1 ? "it" : "them") yourself." : nil
        }
    }
}

private struct ReviewCell: View {
    let item: ReviewItem
    let group: ReviewGroup
    @Environment(AppModel.self) private var model

    private var isRejected: Bool { model.isSelected(item.id) }
    private var isRecommended: Bool { item.id == group.group.recommendedKeepIdentifier }

    var body: some View {
        Button {
            Task { await model.toggle(item.id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ContactFrame(asset: item.asset, mark: isRejected ? .reject : isRecommended ? .keep : .none, pixels: 600)
                    .aspectRatio(1, contentMode: .fit)
                Text(item.asset.sizeText).font(.subheadline.weight(.semibold).monospacedDigit())
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.asset.dimensionsText)
                    Text(item.asset.dateText)
                    if group.group.type != .exact {
                        Text(item.id == group.items.first?.id ? "Compared with this one" : "\(min(99, Int((item.similarity * 100).rounded())))% match")
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.secondaryInk)
            }
            .animation(.snappy(duration: 0.2), value: isRejected)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.asset.accessibilityText + (isRecommended ? ", recommended to keep" : ""))
        .accessibilityValue(isRejected ? "Marked for deletion" : "Not marked")
        .accessibilityHint("Double tap to \(isRejected ? "unmark" : "mark for deletion")")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("reviewCell")
    }
}
