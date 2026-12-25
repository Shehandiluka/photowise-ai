import PhotoWiseCore
import SwiftUI

/// Five different figures that are easy to mix up, each with its own card and its own words.
struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var log: [DeletionLogEntry] = []
    @State private var biggest: [IndexedPhoto] = []
    @State private var free: Int64?
    @State private var total: Int64?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !model.access.canRead { AccessNeeded() } else if !model.hasLoaded { Skeleton() } else if model.stats.totalAssets == 0 { ScanCard() } else {
                    originals
                    location
                    device
                    BackupLink()
                    savings
                    if model.years.count > 1 { YearCard(years: model.years) }
                    if !biggest.isEmpty { largest }
                    history
                }
            }
            .padding(Space.l)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Storage")
        .toolbarTitleDisplayMode(.inlineLarge)
        .task(id: model.revision) {
            free = DeviceStorage.available
            total = DeviceStorage.total
            do {
                log = try await model.index.deletionLog(limit: 10)
                biggest = try await model.index.list(.videosBySize, limit: 3)
            } catch { model.report(error) }
        }
    }

    private var originals: some View {
        let s = model.stats
        let parts: [(String, Int, Int64, Color)] = [
            (tr("Videos"), s.videos, s.videoBytes, Theme.video), (tr("Photos"), s.otherPhotos, s.otherPhotoBytes, Theme.keep), (tr("Screenshots"), s.screenshots, s.screenshotBytes, Theme.caution),
        ]
        return Card {
            Text("Your library").font(.headline)
            Text(s.totalBytes.fileSizeText).font(.figure).lineLimit(1).minimumScaleFactor(0.6)
            SplitBar(parts: parts.map { .init(id: $0.0, value: Double($0.2), color: $0.3) }, height: 16)
            ForEach(parts.filter { $0.1 > 0 }, id: \.0) { p in line(p.0, p.1, p.2, p.3) }
            Divider()
            line(tr("Total"), s.totalAssets, s.totalBytes, .clear)
            Text(s.exactSizeCount == s.totalAssets ? "The size of the originals, wherever they are. Not the space used on this iPhone. Screenshots are listed apart from other photos, so nothing is counted twice."
                : "The size of the originals, wherever they are. Not the space used on this iPhone. \(plural(s.totalAssets - s.exactSizeCount, "size is", "sizes are")) estimated.")
                .font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }

    private func line(_ name: String, _ count: Int, _ bytes: Int64, _ color: Color) -> some View {
        HStack(spacing: Space.s) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(name)
            Text(count.formatted()).foregroundStyle(Theme.secondaryInk)
            Spacer()
            Text(bytes.fileSizeText)
        }
        .font(.subheadline.monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    private var location: some View {
        let s = model.stats, unknown = s.unknownLocation
        return Card {
            Text("Where the originals are").font(.headline)
            SplitBar(parts: [.init(id: "l", value: Double(s.localOriginals), color: Theme.keep), .init(id: "c", value: Double(s.cloudOriginals), color: Theme.video), .init(id: "u", value: Double(unknown), color: Theme.hairline)])
            line(tr("On this iPhone"), s.localOriginals, s.localBytes, Theme.keep)
            line(tr("In iCloud only"), s.cloudOriginals, s.cloudBytes, Theme.video)
            if unknown > 0 { HStack(spacing: Space.s) { Circle().fill(Theme.hairline).frame(width: 9, height: 9); Text("Not known"); Text(unknown.formatted()).foregroundStyle(Theme.secondaryInk); Spacer() }.font(.subheadline.monospacedDigit()) }
            Text("As each item was last checked. iOS moves originals in and out by itself, and the small previews it keeps also take space, so this is a guide. Apps can’t see how full your iCloud is. For that, open Settings, your name, iCloud.")
                .font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }

    @ViewBuilder
    private var device: some View {
        if let free, let total {
            Card {
                Text("This iPhone").font(.headline)
                SplitBar(parts: [.init(id: "used", value: Double(max(0, total - free)), color: Theme.ink), .init(id: "free", value: Double(free), color: Theme.hairline)])
                Text("\(free.fileSizeText) free of \(total.fileSizeText)").font(.subheadline.weight(.semibold))
                Text("Measured by iOS for all apps together, including space it can clear when needed.").font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
        }
    }

    private var savings: some View {
        Card {
            Text("Savings").font(.headline)
            step(tr("Could be freed"), model.stats.potentialSavings, tr("Extra copies you could delete. An estimate"))
            Divider()
            step(tr("Marked now"), model.selectedBytes, plural(model.selection.count, "item"))
            Divider()
            step(tr("Deleted"), model.stats.deletedBytes, tr("\(plural(model.stats.deletedCount, "item")), confirmed by Photos"))
            Text("Space returns once Recently Deleted is emptied. If the originals were only in iCloud, it returns there and not on this iPhone. Similar shots are not counted.").font(.footnote).foregroundStyle(Theme.secondaryInk)
            if model.stats.potentialSavings > 0 {
                NavigationLink(value: Route.review([.exact, .near], nil, .savings, startAt: nil)) { Text("Review duplicates") }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            }
        }
    }

    private func step(_ title: String, _ bytes: Int64, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
            Spacer()
            Text(bytes.fileSizeText).font(.body.weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private var largest: some View {
        NavigationLink(value: Route.videos(recordingsOnly: false)) {
            Card {
                HStack {
                    Text("Largest videos").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondaryInk)
                }
                HStack(alignment: .top, spacing: Space.s) {
                    ForEach(biggest) { v in
                        VStack(spacing: 4) {
                            ContactFrame(asset: v.asset).aspectRatio(0.9, contentMode: .fit)
                            Text(v.asset.sizeText).font(.caption.monospacedDigit())
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var history: some View {
        Card {
            Text("Deletion history").font(.headline)
            if log.isEmpty { Text("Nothing deleted with PhotoWise yet.").font(.subheadline).foregroundStyle(Theme.secondaryInk) }
            ForEach(log) { e in
                HStack {
                    VStack(alignment: .leading) {
                        Text(e.date.formatted(date: .abbreviated, time: .shortened))
                        Text(e.failedCount > 0 ? "\(plural(e.deletedCount, "item")), \(e.failedCount) failed" : plural(e.deletedCount, "item")).font(.footnote).foregroundStyle(Theme.secondaryInk)
                    }
                    Spacer()
                    Text(e.bytes.fileSizeText).monospacedDigit()
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
