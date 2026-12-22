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
                        EmptyState(symbol: "checkmark.circle", title: "All clear", message: "No category has anything in it.", actionTitle: "Show empty categories") { hidesEmpty = false }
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
            let size = type.countsAsDuplicate && w.extra > 0 ? "\(w.extra.fileSizeText) in extras" : plural(w.items, "item")
            return Item(id: id, title: title, symbol: symbol, detail: detail, count: w.groups, unit: w.groups == 1 ? "group" : "groups", size: size, route: .groups(type, kind), color: kind == .video ? Theme.video : Theme.keep)
        }
        func items(_ id: String, _ title: String, _ symbol: String, _ detail: String, _ count: Int, _ bytes: Int64, _ route: Route, _ color: Color = Theme.keep) -> Item {
            Item(id: id, title: title, symbol: symbol, detail: detail, count: count, unit: count == 1 ? "item" : "items", size: bytes.fileSizeText, route: route, color: color)
        }
        let s = model.stats, documents = model.categories[.document] ?? (0, 0)
        let all: [(String, [Item])] = [
            ("Copies", [
                group("exact", .exact, nil, "Exact duplicates", "doc.on.doc", "Identical, byte for byte"),
                group("near", .near, .image, "Near duplicates", "square.on.square", "One photo, resized or saved again"),
                group("nearVideos", .near, .video, "Duplicate videos", "film.stack", "Same length, matching frames"),
            ]),
            ("Same moment", [
                group("burst", .burst, nil, "Bursts", "square.stack.3d.down.right", "Shots within seconds"),
                group("similar", .similar, .image, "Similar photos", "rectangle.on.rectangle.angled", model.canFindSimilar ? "Different takes of one scene" : "Not available on this device"),
                group("similarVideos", .similar, .video, "Similar videos", "video.badge.ellipsis", "Alike at first sight only"),
            ]),
            ("Clutter", [
                items("screenshots", "Screenshots", "camera.viewfinder", "Saved from your screen", s.screenshots, s.screenshotBytes, .screenshots),
                items("blurry", "Blurry photos", "drop.halffull", "Soft across the whole frame", s.blurry, model.blurryBytes, .blurry),
                items("documents", "Documents", "doc.text", "Papers and pages", documents.count, documents.bytes, .category(.document)),
                items("videos", "Large videos", "film", "All videos, biggest first", s.videos, s.videoBytes, .videos(recordingsOnly: false), Theme.video),
                items("recordings", "Screen recordings", "record.circle", "Recorded from your screen", model.screenRecordings.count, model.screenRecordings.bytes, .videos(recordingsOnly: true), Theme.video),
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
                Text(item.count == 0 ? "Nothing here" : item.size).font(.footnote.monospacedDigit()).foregroundStyle(item.count == 0 ? Theme.secondaryInk : item.color)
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

    private var shown: [ReviewGroup] { (groups ?? []).filter { $0.group.level >= minimum } }

    var body: some View {
        Group {
            if groups != nil {
                if shown.isEmpty {
                    EmptyState(symbol: "checkmark.circle", title: "Nothing waiting", message: minimum > .low ? "No group is this certain. Change the filter to see the rest." : "No group here needs a decision.")
                } else { list }
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle(kind == .video ? (type == .near ? "Duplicate videos" : "Similar videos") : type.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Sort and filter", systemImage: "line.3.horizontal.decrease") {
                Picker("Order", selection: $order) { ForEach(GroupOrder.allCases) { Text($0.title).tag($0) } }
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
                ForEach(shown) { g in
                    NavigationLink(value: Route.review([type], kind, order, startAt: g.id)) { GroupCard(group: g) }.buttonStyle(.plain).accessibilityIdentifier("groupCard")
                }
            }
            .padding(Space.l)
        }
    }
}

private struct GroupCard: View {
    let group: ReviewGroup
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(spacing: Space.s) {
            HStack(spacing: 3) {
                ForEach(group.items.prefix(3)) { item in
                    ContactFrame(asset: item.asset, mark: model.isSelected(item.id) ? .reject : .none)
                        .aspectRatio(group.items.count == 2 ? 1.05 : 0.8, contentMode: .fit)
                        .overlay {
                            if item.id == group.items.prefix(3).last?.id, group.items.count > 3 {
                                Text("+\(group.items.count - 3)").font(.title3.bold()).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.45)).clipShape(.rect(cornerRadius: Radius.photo))
                            }
                        }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(plural(group.items.count, group.group.kind == .video ? "video" : "photo") + ", " + group.items.reduce(Int64(0)) { $0 + $1.asset.fileSize }.fileSizeText).font(.subheadline.weight(.semibold))
                    Text(group.items.first?.asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "No date").font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
                Spacer()
                ConfidenceTag(level: group.group.level)
            }
        }
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .combine)
    }
}

/// Words, not a percentage: likeness is never proof that two files are the same.
struct ConfidenceTag: View {
    let level: MatchConfidence
    var body: some View {
        Text(level.title).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.13), in: .capsule)
    }
    private var color: Color { level >= .high ? Theme.keep : level == .possible ? Theme.caution : Theme.secondaryInk }
}
