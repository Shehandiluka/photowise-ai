import PhotoWiseCore
import SwiftUI

struct CleanView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        Group {
            if !model.access.canRead {
                ScrollView { AccessNeeded().padding(16) }
            } else if !model.hasLoaded {
                ProgressView()
            } else if !model.hasScanned {
                if model.isScanning { ScrollView { ScanningCard().padding(16) } } else {
                    EmptyState(symbol: "square.grid.3x3", title: "Nothing to show yet", message: "Scan your library to find copies, blurry shots and large videos.", actionTitle: "Scan my library") {
                        model.startScan()
                    }
                }
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .navigationTitle("Clean")
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                heading("Copies")
                group(.exact, "doc.on.doc", "Identical files, byte for byte")
                group(.near, "square.on.square", "Resized or re-saved versions of one photo")
                heading("Same moment").padding(.top, 14)
                group(.burst, "square.stack.3d.down.right", "Shots taken within seconds")
                group(.similar, "rectangle.on.rectangle.angled", "Different takes of one scene")
                if !model.canFindSimilar {
                    Notice(symbol: "exclamationmark.triangle", text: "This device can’t run the model that finds similar photos. Copies and bursts still work.")
                }
                heading("Clutter").padding(.top, 14)
                link(.screenshots, "camera.viewfinder", "Screenshots", model.stats.screenshotBytes.fileSizeText, model.stats.screenshots)
                link(.blurry, "drop.halffull", "Blurry photos", "Soft across the whole frame", model.stats.blurry)
                link(.videos, "film", "Large videos", "Biggest first, \(model.stats.videoBytes.fileSizeText) in total", model.stats.videos)
            }
            .padding(16)
        }
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.headline).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
    }

    private func group(_ type: GroupType, _ symbol: String, _ detail: String) -> some View {
        NavigationLink(value: Route.groups(type)) {
            LinkRow(symbol: symbol, title: type.title, detail: detail, trailing: (model.stats.groupCounts[type] ?? 0).formatted())
        }
        .accessibilityIdentifier("clean.\(type.rawValue)")
    }

    private func link(_ route: Route, _ symbol: String, _ title: String, _ detail: String, _ count: Int) -> some View {
        NavigationLink(value: route) { LinkRow(symbol: symbol, title: title, detail: detail, trailing: count.formatted()) }
    }
}

struct GroupListView: View {
    let type: GroupType
    @Environment(AppModel.self) private var model
    @State private var groups: [ReviewGroup]?
    @State private var showReviewed = false

    var body: some View {
        Group {
            if let groups {
                if groups.isEmpty {
                    EmptyState(symbol: "checkmark.circle", title: "Nothing waiting", message: "No \(type.title.lowercased()) need a decision.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(groups) { g in
                                NavigationLink(value: Route.review([type], startAt: g.id)) { GroupCard(group: g) }.buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Toggle("Show reviewed", systemImage: "eye", isOn: $showReviewed) }
        .task(id: "\(model.revision)-\(showReviewed)") {
            do { groups = try await model.index.reviewGroups(type, includeReviewed: showReviewed, limit: 20_000) } catch { model.report(error) }
        }
    }
}

private struct GroupCard: View {
    let group: ReviewGroup
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            HStack(spacing: 4) {
                ForEach(group.items.prefix(4)) { item in
                    ContactFrame(asset: item.asset, mark: model.isSelected(item.id) ? .reject : .none, pixels: 240)
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            HStack {
                Text(plural(group.items.count, group.items.allSatisfy { $0.asset.kind == .video } ? "video" : "photo")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(group.items.first?.asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "").font(.subheadline)
                    .foregroundStyle(Theme.secondaryInk)
            }
            .foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}
