import PhotoWiseCore
import SwiftUI

struct CleanView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("hideEmptyCategories") private var hidesEmpty = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !model.access.canRead { AccessNeeded() } else if !model.hasLoaded { Skeleton() } else if !model.hasScanned { ScanCard() } else {
                    if model.isScanning { ScanningCard() }
                    if sections.allSatisfy(\.items.isEmpty) {
                        EmptyState(symbol: "checkmark.circle", title: tr("All clear"), message: tr("No category has anything in it."), actionTitle: tr("Show empty categories")) { hidesEmpty = false }
                    }
                    ForEach(sections.filter { !$0.items.isEmpty }, id: \.title) { section in
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionTitle(section.title)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 280 : 155), spacing: Space.m, alignment: .top)], spacing: Space.m) {
                                ForEach(section.items) { item in
                                    NavigationLink(value: item.route) { CategoryCard(item: item) }.buttonStyle(.plain).accessibilityIdentifier("clean.\(item.id)")
                                }
                            }
                        }
                    }
                    Text("One item can be in several categories, so these counts don’t add up to your library.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
            }
            .padding(Space.l)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Clean")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            if model.hasScanned {
                Menu("Options", systemImage: "line.3.horizontal.decrease") { Toggle("Hide empty categories", isOn: $hidesEmpty) }
            }
        }
    }

    struct Item: Identifiable {
        let id: String, title: String, symbol: String, detail: String, count: Int, unit: String, size: String, route: Route
        var color = Theme.keep
    }

    private var sections: [(title: String, items: [Item])] {
        func group(_ id: String, _ type: GroupType, _ kind: MediaKind?, _ title: String, _ symbol: String, _ detail: String) -> Item {
            let w = model.waiting([type], kind)
            let size = type.countsAsDuplicate && w.extra > 0 ? tr("\(w.extra.fileSizeText) in extras") : plural(w.items, "item")
            return Item(id: id, title: title, symbol: symbol, detail: detail, count: w.groups, unit: tr(w.groups == 1 ? "group" : "groups"), size: size, route: .groups(type, kind), color: kind == .video ? Theme.video : Theme.keep)
        }
        func items(_ id: String, _ title: String, _ symbol: String, _ detail: String, _ count: Int, _ bytes: Int64, _ route: Route, _ color: Color = Theme.keep) -> Item {
            Item(id: id, title: title, symbol: symbol, detail: detail, count: count, unit: tr(count == 1 ? "item" : "items"), size: bytes.fileSizeText, route: route, color: color)
        }
        let s = model.stats, documents = model.categories[.document] ?? (0, 0)
        let all: [(String, [Item])] = [
            (tr("Copies"), [
                group("exact", .exact, nil, tr("Exact duplicates"), "doc.on.doc", tr("Identical, byte for byte")),
                group("near", .near, .image, tr("Near duplicates"), "square.on.square", tr("One photo, resized or saved again")),
                group("nearVideos", .near, .video, tr("Duplicate videos"), "film.stack", tr("Same length, matching frames")),
            ]),
            (tr("Same moment"), [
                group("burst", .burst, nil, tr("Bursts"), "square.stack.3d.down.right", tr("Shots within seconds")),
                group("similar", .similar, .image, tr("Similar photos"), "rectangle.on.rectangle.angled", model.canFindSimilar ? tr("Different takes of one scene") : tr("Not available on this device")),
                group("similarVideos", .similar, .video, tr("Similar videos"), "video.badge.ellipsis", tr("Alike at first sight only")),
            ]),
            (tr("Clutter"), [
                items("screenshots", tr("Screenshots"), "camera.viewfinder", tr("Saved from your screen"), s.screenshots, s.screenshotBytes, .screenshots),
                items("blurry", tr("Blurry photos"), "drop.halffull", tr("Soft across the whole frame"), s.blurry, model.blurryBytes, .blurry),
                items("documents", tr("Documents"), "doc.text", tr("Papers and pages"), documents.count, documents.bytes, .category(.document)),
                items("videos", tr("Large videos"), "film", tr("All videos, biggest first"), s.videos, s.videoBytes, .videos(recordingsOnly: false), Theme.video),
                items("recordings", tr("Screen recordings"), "record.circle", tr("Recorded from your screen"), model.screenRecordings.count, model.screenRecordings.bytes, .videos(recordingsOnly: true), Theme.video),
            ]),
        ]
        return all.map { ($0.0, $0.1.filter { !hidesEmpty || $0.count > 0 }) }
    }
}

private struct CategoryCard: View {
    let item: CleanView.Item
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top) {
                IconTile(symbol: item.symbol, color: item.color)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondaryInk.opacity(0.7)).padding(.top, 4)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(item.count.formatted()).font(.title2.weight(.semibold).monospacedDigit())
                    Text(item.unit).font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
                Text(item.count == 0 ? tr("Nothing here") : item.size).font(.footnote.monospacedDigit()).foregroundStyle(item.count == 0 ? Theme.secondaryInk : item.color)
            }
            Text(item.detail).font(.caption).foregroundStyle(Theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 172, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: Radius.card))
        .opacity(item.count == 0 ? 0.7 : 1)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct GroupListView: View {
    let type: GroupType
    let kind: MediaKind?
    @Environment(AppModel.self) private var model
    @State private var groups: [ReviewGroup]?
    @State private var showReviewed = false
    @State private var order = GroupOrder.savings
    @State private var minimum = MatchConfidence.low
    @State private var isMarkingMany = false

    private var shown: [ReviewGroup] { (groups ?? []).filter { $0.group.level >= minimum } }

    var body: some View {
        Group {
            if groups != nil {
                if shown.isEmpty {
                    EmptyState(symbol: "checkmark.circle", title: tr("Nothing waiting"), message: minimum > .low ? tr("No group is this certain. Change the filter to see the rest.") : tr("No group here needs a decision."))
                } else { list }
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground(isWide: true)
        .foregroundStyle(Theme.ink)
        .navigationTitle(kind == .video ? (type == .near ? tr("Duplicate videos") : tr("Similar videos")) : trCore(type.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Sort and filter", systemImage: "line.3.horizontal.decrease") {
                Picker("Order", selection: $order) { ForEach(GroupOrder.allCases) { Text(trCore($0.title)).tag($0) } }
                if type != .exact {
                    Picker("Certainty", selection: $minimum) {
                        Text("Any certainty").tag(MatchConfidence.low)
                        Text("Possible or better").tag(MatchConfidence.possible)
                        Text("High or better").tag(MatchConfidence.high)
                        if type == .near { Text("Very high only").tag(MatchConfidence.veryHigh) }
                    }
                }
                Toggle("Include reviewed", isOn: $showReviewed)
            }
        }
        .task(id: "\(model.revision)-\(showReviewed)-\(order.rawValue)") {
            do { groups = try await model.index.reviewGroups(type, kind: kind, includeReviewed: showReviewed, order: order, limit: 20_000) } catch { model.report(error) }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.m) {
                Text(plural(shown.count, "group")).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
                NavigationLink(value: Route.review([type], kind, order, startAt: nil)) { Text("Review one by one") }.buttonStyle(PrimaryButtonStyle())
                if surest.count > 1 {
                    Button("Mark the extras in \(surest.count) surest groups") { isMarkingMany = true }.buttonStyle(QuietButtonStyle(color: Theme.keep)).accessibilityIdentifier("markMany")
                }
                Text("Tap a circle to mark a photo here. Tap the photo to see the group.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Space.m, alignment: .top)], spacing: Space.m) {
                    ForEach(shown) { g in GroupCard(group: g, route: .review([type], kind, order, startAt: g.id)) }
                }
            }
            .padding(Space.l)
        }
        .confirmationDialog("Mark the extras?", isPresented: $isMarkingMany, titleVisibility: .visible) {
            Button("Mark \(plural(manyIDs.count, "item"))") { let ids = manyIDs; Task { await model.setSelected(true, ids) } }
        } message: { Text("One copy stays unmarked in each of \(surest.count) groups. Favorites, hidden and recent items are left out. Nothing is deleted yet, so you can look through them first.") }
    }

    /// Only copies that are identical or all but certain, with nothing marked in them so far.
    private var surest: [ReviewGroup] {
        guard type.countsAsDuplicate else { return [] }
        return shown.filter { g in g.group.level >= .veryHigh && !g.items.contains { model.isSelected($0.id) } && !model.settings.policy.suggestedSelection(in: g).isEmpty }
    }
    private var manyIDs: [String] {
        let groups = surest, keep = Set(groups.compactMap(\.group.recommendedKeepIdentifier))
        return Array(Set(groups.flatMap { model.settings.policy.suggestedSelection(in: $0) }).subtracting(keep))
    }
}

/// One group in the list. A tap on a photo opens the group, a tap on its corner marks the photo right here.
private struct GroupCard: View {
    let group: ReviewGroup
    let route: Route
    @Environment(AppModel.self) private var model
    private static let most = 6

    private var shown: [ReviewItem] { Array(group.items.prefix(Self.most)) }
    private var marked: Int { group.items.filter { model.isSelected($0.id) }.count }
    private var suggestion: [String] { model.settings.policy.suggestedSelection(in: group) }

    var body: some View {
        Card(spacing: Space.s) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: group.items.count == 2 || group.items.count == 4 ? 2 : 3), spacing: 3) {
                ForEach(shown) { picture($0) }
            }
            NavigationLink(value: route) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(plural(group.items.count, group.group.kind == .video ? "video" : "photo") + ", " + group.items.reduce(Int64(0)) { $0 + $1.asset.fileSize }.fileSizeText).font(.subheadline.weight(.semibold))
                        Text(group.items.first?.asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? tr("No date")).font(.footnote).foregroundStyle(Theme.secondaryInk)
                    }
                    Spacer()
                    ConfidenceTag(level: group.group.level)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityIdentifier("groupCard")
            if marked == group.items.count {
                Notice(symbol: "exclamationmark.triangle", text: tr("All of them are marked. None would be left in your library."))
                if let keep = group.group.recommendedKeepIdentifier { Button("Keep the best one") { set(false, [keep]) }.buttonStyle(QuietButtonStyle(color: Theme.keep)) }
            } else if marked > 0 {
                Button("Unmark all") { set(false, group.items.map(\.id)) }.buttonStyle(QuietButtonStyle())
            } else if !suggestion.isEmpty {
                Button("Keep the best, mark \(suggestion.count)") { set(true, suggestion) }.buttonStyle(QuietButtonStyle(color: Theme.keep)).accessibilityIdentifier("keepBest")
            }
        }
        .foregroundStyle(Theme.ink)
        .sensoryFeedback(.selection, trigger: marked)
    }

    private func picture(_ item: ReviewItem) -> some View {
        let isMarked = model.isSelected(item.id), isMore = item.id == shown.last?.id && group.items.count > Self.most
        let isBest = item.id == group.group.recommendedKeepIdentifier
        return NavigationLink(value: route) {
            ContactFrame(asset: item.asset, mark: isMarked ? .reject : marked > 0 && isBest ? .keep : .none)
                .aspectRatio(group.items.count == 2 ? 1.05 : 0.9, contentMode: .fit)
                .overlay {
                    if isMore {
                        Text("+\(group.items.count - Self.most + 1)").font(.title3.bold()).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.5)).clipShape(.rect(cornerRadius: Radius.photo))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.asset.accessibilityText)
        .overlay(alignment: .topTrailing) {
            if !isMore {
                Button { set(!isMarked, [item.id]) } label: {
                    Image(systemName: isMarked ? "xmark.circle.fill" : "circle").font(.title3.weight(.semibold))
                        .foregroundStyle(.white, isMarked ? Theme.rejectFill : .clear)
                        .shadow(color: .black.opacity(0.7), radius: 2)
                        .frame(width: 46, height: 46).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isMarked ? tr("Unmark") : tr("Mark for deletion")).accessibilityValue(item.asset.dateText)
                .accessibilityIdentifier("markInList")
            }
        }
    }

    private func set(_ marked: Bool, _ ids: [String]) { Task { await model.setSelected(marked, ids) } }
}

/// Words, not a percentage: likeness is never proof that two files are the same.
struct ConfidenceTag: View {
    let level: MatchConfidence
    var body: some View {
        Text(trCore(level.title)).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.13), in: .capsule)
    }
    private var color: Color { level >= .high ? Theme.keep : level == .possible ? Theme.caution : Theme.secondaryInk }
}
