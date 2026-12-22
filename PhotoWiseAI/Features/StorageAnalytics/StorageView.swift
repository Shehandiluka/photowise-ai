import Charts
import PhotoWiseCore
import SwiftUI

struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var log: [DeletionLogEntry] = []
    @State private var biggest: [IndexedPhoto] = []
    @State private var free: Int64?
    @State private var total: Int64?

    var body: some View {
        Group {
            if model.stats.totalAssets == 0 {
                EmptyState(symbol: "chart.bar.xaxis", title: "No numbers yet", message: "Storage details appear after the first scan.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        breakdown
                        if model.years.count > 1 { byYear }
                        savings
                        if !biggest.isEmpty { largest }
                        device
                        if !log.isEmpty { history }
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Storage")
        .task(id: model.revision) {
            free = DeviceStorage.available
            total = DeviceStorage.total
            do {
                log = try await model.index.deletionLog(limit: 10)
                biggest = try await model.index.list(.videosBySize, limit: 3)
            } catch { model.report(error) }
        }
    }

    private struct Slice: Identifiable { let id: String; let bytes: Int64; let count: Int; let color: Color }

    private var breakdown: some View {
        let s = model.stats
        let slices = [
            Slice(id: "Videos", bytes: s.videoBytes, count: s.videos, color: Theme.video),
            Slice(id: "Photos", bytes: s.imageBytes - s.screenshotBytes, count: s.images - s.screenshots, color: Theme.keep),
            Slice(id: "Screenshots", bytes: s.screenshotBytes, count: s.screenshots, color: Theme.caution),
        ].filter { $0.count > 0 }
        return Card {
            Text(s.totalBytes.fileSizeText).font(.figure)
            Text(s.exactSizeCount == s.totalAssets ? "Size of the originals in your library" : "Size of the originals. \(plural(s.totalAssets - s.exactSizeCount, "item is", "items are")) estimated")
                .font(.subheadline).foregroundStyle(Theme.secondaryInk)
            Chart(slices) { BarMark(x: .value("Size", $0.bytes)).foregroundStyle($0.color).cornerRadius(3) }
                .chartXAxis(.hidden).chartXScale(domain: 0...max(1, s.totalBytes)).frame(height: 26)
                .accessibilityHidden(true)
            ForEach(slices) { x in
                HStack {
                    RoundedRectangle(cornerRadius: 2).fill(x.color).frame(width: 12, height: 12)
                    Text(x.id)
                    Text(x.count.formatted()).foregroundStyle(Theme.secondaryInk)
                    Spacer()
                    Text(x.bytes.fileSizeText).monospacedDigit()
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            Text("If Optimize iPhone Storage is on, many originals live in iCloud and take less room here.").font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }

    private var byYear: some View {
        Card {
            Text("Size by year taken").font(.headline)
            Chart(model.years, id: \.year) {
                BarMark(x: .value("Year", "’" + String(String($0.year).suffix(2))), y: .value("Size", $0.bytes)).foregroundStyle(Theme.keep).cornerRadius(3)
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let bytes = v.as(Int64.self) { Text(bytes.fileSizeText) } } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisValueLabel() } }
            .frame(height: 180)
        }
    }

    private var savings: some View {
        Card {
            Text("Savings, step by step").font(.headline)
            step("Possible", model.stats.potentialSavings, "Extra copies you could delete. An estimate.")
            step("Marked now", model.selectedBytes, plural(model.selection.count, "item"))
            step("Deleted", model.stats.deletedBytes, "\(plural(model.stats.deletedCount, "item")), confirmed with your library")
            Text("The space itself returns after Recently Deleted is emptied. Similar photos aren’t counted as savings.").font(.footnote).foregroundStyle(Theme.secondaryInk)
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
        NavigationLink(value: Route.videos) {
            Card {
                HStack {
                    Text("Largest videos").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryInk)
                }
                HStack(spacing: 6) {
                    ForEach(biggest) { v in
                        VStack(spacing: 4) {
                            ContactFrame(asset: v.asset, pixels: 300).aspectRatio(1, contentMode: .fit)
                            Text(v.asset.sizeText).font(.caption.monospacedDigit())
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var device: some View {
        if let free, let total {
            Card {
                Text("This iPhone").font(.headline)
                ProgressView(value: Double(max(0, total - free)), total: Double(total)).tint(Theme.ink)
                Text("\(free.fileSizeText) free of \(total.fileSizeText)").font(.subheadline)
                Text("Measured by iOS, including space it can clear when needed.").font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
        }
    }

    private var history: some View {
        Card {
            Text("Deletion history").font(.headline)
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
