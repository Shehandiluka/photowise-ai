import PhotoWiseCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.access.canRead {
                    AccessNeeded()
                } else if !model.hasLoaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    library
                    if model.isScanning { ScanningCard() } else if !model.hasScanned { firstScan } else { results }
                    if let message = model.scanMessage { Notice(symbol: "info.circle", text: message) }
                    if model.stats.deletedCount > 0 { cleaned }
                    NavigationLink(value: Route.googlePhotos) {
                        LinkRow(symbol: "cloud", title: "Google Photos Assistant", detail: "Check your backup before you delete")
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("PhotoWise AI")
        .toolbar {
            if model.hasScanned && !model.isScanning {
                Button("Scan again", systemImage: "arrow.clockwise") { model.startScan() }
            }
        }
        .refreshable { await model.refresh() }
    }

    private var library: some View {
        Card {
            if model.stats.totalAssets > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.stats.totalAssets.formatted()).font(.figure).accessibilityIdentifier("totalAssets")
                    Text("\(plural(model.stats.images, "photo")) and \(plural(model.stats.videos, "video")), \(model.stats.exactSizeCount == model.stats.totalAssets ? "" : "about ")\(model.stats.totalBytes.fileSizeText)")
                        .font(.subheadline).foregroundStyle(Theme.secondaryInk)
                }
                .accessibilityElement(children: .combine)
                if model.years.count > 1 { YearStrip(years: model.years) }
            } else {
                Text("Your library, not scanned yet").font(.headline)
                Text("The scan reads small previews only. Originals are never downloaded from iCloud.")
                    .font(.subheadline).foregroundStyle(Theme.secondaryInk)
            }
            if model.access == .limited {
                NavigationLink(value: Route.permissions) {
                    Notice(symbol: "photo.badge.exclamationmark", text: "Limited access. These numbers cover only the photos you picked.")
                }
            }
        }
    }

    private var firstScan: some View {
        Button("Scan my library") {
            model.startScan()
            coordinator.paths[.home, default: []].append(.scan)
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    @ViewBuilder
    private var results: some View {
        let s = model.stats
        let waiting = GroupType.allCases.reduce(0) { $0 + (s.groupCounts[$1] ?? 0) }
        Card {
            Text("Ready to review").font(.headline)
            if waiting == 0 {
                Text("No matching photos are waiting for a decision.").font(.subheadline).foregroundStyle(Theme.secondaryInk)
            } else {
                if s.potentialSavings > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.potentialSavings.fileSizeText).font(.figure).foregroundStyle(Theme.keep)
                        Text("possible saving from \(plural(s.extraCopies, "extra copy", "extra copies")). An estimate, until you delete and empty Recently Deleted.")
                            .font(.subheadline).foregroundStyle(Theme.secondaryInk)
                    }
                    .accessibilityElement(children: .combine)
                }
                NavigationLink(value: Route.review(GroupType.allCases, startAt: nil)) { Text("Start Smart Review") }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("startReview")
                Text("\(plural(waiting, "group")) waiting, copies first").font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
        }
        if s.pending > 0 {
            Card {
                Text("Scan not finished").font(.headline)
                Text("\(plural(s.pending, "item")) left to check. PhotoWise continues where it stopped.").font(.subheadline).foregroundStyle(Theme.secondaryInk)
                Button("Continue scan") { model.startScan(retrySkipped: false) }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            }
        }
        if s.skipped > 0 {
            NavigationLink(value: Route.skipped) {
                LinkRow(symbol: "icloud.slash", title: "\(plural(s.skipped, "item")) not checked", detail: "See why, and what to do about it")
            }
        }
    }

    private var cleaned: some View {
        Card {
            Text("Deleted with PhotoWise").font(.headline)
            Text("\(plural(model.stats.deletedCount, "item")), \(model.stats.deletedBytes.fileSizeText)").font(.smallFigure)
            Text("Space comes back once Recently Deleted is emptied, or after 30 days.").font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }
}

/// The library as a strip of film, one frame per year, tall where there is a lot.
private struct YearStrip: View {
    let years: [(year: Int, count: Int, bytes: Int64)]

    var body: some View {
        let peak = max(1, years.map(\.count).max() ?? 1)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(years, id: \.year) { y in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.keep.opacity(0.35 + 0.65 * Double(y.count) / Double(peak)))
                            .frame(width: 34, height: max(6, 56 * CGFloat(y.count) / CGFloat(peak)))
                        Text(String(y.year % 100).count == 1 ? "’0\(y.year % 100)" : "’\(y.year % 100)")
                            .font(.caption2.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
                    }
                    .accessibilityElement()
                    .accessibilityLabel("\(String(y.year)): \(plural(y.count, "item"))")
                }
            }
            .frame(minHeight: 78, alignment: .bottom)
        }
        .defaultScrollAnchor(.trailing)
    }
}

struct ScanningCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationLink(value: Route.scan) {
            Card {
                let p = model.progress ?? ScanProgress()
                HStack {
                    Text(p.isPaused ? "Scan paused" : p.stage.title).font(.headline)
                    Spacer()
                    Text(p.fraction.formatted(.percent.precision(.fractionLength(0)))).font(.smallFigure)
                }
                ProgressView(value: p.fraction).tint(Theme.keep)
                Text("Tap for details").font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
        }
        .buttonStyle(.plain)
    }
}

struct LinkRow: View {
    let symbol: String
    let title: String
    let detail: String
    var trailing: String?
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Theme.keep).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryInk) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryInk)
        }
        .padding(16)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.corner))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
