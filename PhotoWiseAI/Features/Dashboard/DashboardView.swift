import Charts
import PhotoWiseCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                header
                if !model.access.canRead {
                    AccessNeeded()
                    assistant
                } else if !model.hasLoaded {
                    Skeleton()
                } else {
                    if model.access == .limited { limited }
                    if model.stats.totalAssets > 0 { LibraryCard() }
                    ScanCard()
                    if let message = model.scanMessage { Notice(symbol: "info.circle", text: message) }
                    if model.hasScanned {
                        savings
                        recommendations
                        quickActions
                    }
                    if model.years.count > 1 { YearCard(years: model.years) }
                    assistant
                }
            }
            .padding(.horizontal, Space.l).padding(.bottom, Space.xl)
            .animation(Motion.standard, value: model.isScanning)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("PhotoWise AI")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            if model.hasScanned && !model.isScanning && model.access.canRead {
                Button("Scan again", systemImage: "arrow.clockwise") { model.startScan() }
            }
        }
        .refreshable { await model.refresh() }
    }

    private var header: some View {
        Text(greeting + ". " + status).font(.subheadline).foregroundStyle(Theme.secondaryInk).accessibilityIdentifier("homeStatus")
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return tr("Good morning")
        case 12..<18: return tr("Good afternoon")
        default: return tr("Good evening")
        }
    }

    private var status: String {
        if model.isScanning { return tr("A scan is running.") }
        guard let s = model.lastSession, model.hasScanned else { return tr("Your library hasn’t been scanned yet.") }
        let when = (s.completionDate ?? s.startDate).formatted(.relative(presentation: .named))
        switch s.status {
        case .completed: return tr("Whole library checked \(when).")
        case .partial: return tr("Checked \(when), with some gaps.")
        default: return tr("Last scan stopped \(when).")
        }
    }

    private var limited: some View {
        NavigationLink(value: Route.permissions) {
            Notice(symbol: "photo.badge.exclamationmark", text: tr("Limited access. Everything here covers only the photos you picked. Tap to change."))
        }
    }

    /// Two separate facts. What might be saved is never added to what was.
    private var savings: some View {
        Card {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Space.xl) { possible; freed }
                VStack(alignment: .leading, spacing: Space.m) { possible; freed }
            }
        }
    }
    private var possible: some View {
        figure(model.stats.potentialSavings.fileSizeText, tr("Could be freed"), tr("An estimate, from \(plural(model.stats.extraCopies, "extra copy", "extra copies"))"), Theme.keep)
    }
    private var freed: some View {
        figure(model.stats.deletedBytes.fileSizeText, tr("Deleted so far"), model.stats.deletedCount == 0 ? tr("Nothing yet") : tr("\(plural(model.stats.deletedCount, "item")), confirmed by Photos"), Theme.ink)
    }
    private func figure(_ value: String, _ title: String, _ detail: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(value).font(.smallFigure).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).font(.footnote).foregroundStyle(Theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var recommendations: some View {
        let s = model.stats
        let copies = model.waiting([.exact, .near]), similar = model.waiting([.similar, .burst], .image)
        let rows: [(Route, String, String, String, String)] = [
            (.review([.exact, .near], nil, .savings, startAt: nil), "doc.on.doc", tr("Duplicates"), tr("\(plural(copies.groups, "group")) to review"), copies.extra > 0 ? copies.extra.fileSizeText : ""),
            (.review([.similar, .burst], .image, .savings, startAt: nil), "rectangle.on.rectangle.angled", tr("Similar shots"), tr("\(plural(similar.groups, "group")) to review"), ""),
            (.videos(recordingsOnly: false), "film", tr("Large videos"), plural(s.videos, "video"), s.videoBytes.fileSizeText),
            (.screenshots, "camera.viewfinder", tr("Screenshots"), plural(s.screenshots, "screenshot"), s.screenshotBytes.fileSizeText),
            (.blurry, "drop.halffull", tr("Blurry photos"), plural(s.blurry, "photo"), model.blurryBytes.fileSizeText),
        ]
        let counts = [copies.groups, similar.groups, s.videos, s.screenshots, s.blurry]
        return VStack(spacing: Space.m) {
            SectionTitle(tr("Worth a look")).padding(.top, Space.s)
            if counts.allSatisfy({ $0 == 0 }) {
                Card { Text("Nothing stands out. Your library looks tidy.").foregroundStyle(Theme.secondaryInk) }
            } else {
                VStack(spacing: 0) {
                    ForEach(rows.indices.filter { counts[$0] > 0 }, id: \.self) { i in
                        NavigationLink(value: rows[i].0) { ListRow(symbol: rows[i].1, title: rows[i].2, detail: rows[i].3, trailing: rows[i].4) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(i == 0 ? "startReview" : "recommend\(i)")
                        if i != rows.indices.filter({ counts[$0] > 0 }).last { Divider().padding(.leading, 64) }
                    }
                }
                .background(Theme.surface, in: .rect(cornerRadius: Radius.card))
            }
        }
    }

    private var quickActions: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Space.m)], spacing: Space.m) {
            quick(tr("Clean duplicates"), "square.on.square", .groups(.near, nil))
            quick(tr("Review similar"), "photo.stack", .groups(.similar, .image))
            quick(tr("Find large videos"), "film", .videos(recordingsOnly: false))
            Button { model.startScan() } label: { quickLabel(tr("Analyze library"), "wand.and.rays") }.buttonStyle(QuietButtonStyle()).disabled(model.isScanning)
        }
    }
    private func quick(_ title: String, _ symbol: String, _ route: Route) -> some View {
        NavigationLink(value: route) { quickLabel(title, symbol) }.buttonStyle(QuietButtonStyle())
    }
    private func quickLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).lineLimit(2).minimumScaleFactor(0.85)
    }

    private var assistant: some View {
        NavigationLink(value: Route.googlePhotos) {
            ListRow(symbol: "cloud", title: tr("Google Photos Assistant"), detail: tr("Check your backup before you delete")).background(Theme.surface, in: .rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
    }
}

/// How much there is, counted once. Screenshots are part of the photos.
private struct LibraryCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let s = model.stats
        Card {
            HStack(alignment: .firstTextBaseline, spacing: Space.xl) {
                count(s.images, tr("Photos"), Theme.keep)
                count(s.videos, tr("Videos"), Theme.video)
                Spacer(minLength: 0)
            }
            SplitBar(parts: [.init(id: "p", value: Double(s.imageBytes), color: Theme.keep), .init(id: "v", value: Double(s.videoBytes), color: Theme.video)])
            Text("\(s.totalAssets.formatted()) items, \(s.exactSizeCount == s.totalAssets ? "" : "about ")\(s.totalBytes.fileSizeText) of originals")
                .font(.subheadline.weight(.semibold)).accessibilityIdentifier("totalAssets")
            Text("The size of the originals wherever they are kept. With Optimize iPhone Storage on, many of them take little room on this iPhone.")
                .font(.footnote).foregroundStyle(Theme.secondaryInk)
        }
    }
    private func count(_ n: Int, _ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(n.formatted()).font(.figure).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(.subheadline).foregroundStyle(Theme.secondaryInk)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Start, watch, continue: always the one thing that makes sense now.
struct ScanCard: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        if model.isScanning { ScanningCard() } else if !model.hasScanned {
            Card {
                Text("See what’s worth clearing").font(.headline)
                Text("PhotoWise looks at small previews on this iPhone. Your originals are not downloaded.").font(.subheadline).foregroundStyle(Theme.secondaryInk)
                Button("Scan my library") {
                    model.startScan()
                    coordinator.paths[coordinator.tab, default: []].append(.scan)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        } else {
            if model.stats.pending > 0 {
                Card {
                    Text("Scan not finished").font(.headline)
                    Text("\(plural(model.stats.pending, "item")) left. PhotoWise continues where it stopped.").font(.subheadline).foregroundStyle(Theme.secondaryInk)
                    Button("Resume scan") { model.startScan(retrySkipped: false) }.buttonStyle(PrimaryButtonStyle())
                }
            }
            if model.stats.skipped > 0 {
                NavigationLink(value: Route.skipped) {
                    ListRow(symbol: "icloud", title: tr("\(plural(model.stats.skipped, "item")) not checked yet"), detail: tr("Mostly previews that are still in iCloud"), color: Theme.caution)
                        .background(Theme.surface, in: .rect(cornerRadius: Radius.card))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ScanningCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationLink(value: Route.scan) {
            Card {
                let p = model.progress ?? ScanProgress()
                HStack(alignment: .firstTextBaseline) {
                    Text(p.isPaused ? tr("Scan paused") : trCore(p.stage.title)).font(.headline)
                    Spacer()
                    Text(p.fraction.formatted(.percent.precision(.fractionLength(0)))).font(.smallFigure).contentTransition(.numericText())
                }
                ProgressView(value: p.fraction).tint(Theme.keep).animation(Motion.standard, value: p.fraction)
                Text("Tap for details").font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("scanningCard")
    }
}

/// Size per year, photos and videos stacked. Touch a year to read it.
struct YearCard: View {
    private let years: [YearTotal]
    init(years: [YearTotal]) {
        let known = Dictionary(years.map { ($0.year, $0) }, uniquingKeysWith: { a, _ in a })
        guard let first = known.keys.min(), let last = known.keys.max(), last - first < 60 else { self.years = years; return }
        self.years = (first...last).map { known[$0] ?? YearTotal(year: $0, count: 0, bytes: 0, videoBytes: 0) }
    }
    @State private var picked: String?

    private func name(_ y: YearTotal) -> String { String(y.year) }
    private var current: YearTotal? { years.first { name($0) == picked } }

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text("By year taken").font(.headline)
                Spacer()
                if let c = current { Text("\(name(c)): \(plural(c.count, "item")), \(c.bytes.fileSizeText)").font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondaryInk) }
            }
            Chart(years) { y in
                BarMark(x: .value("Year", name(y)), y: .value("Photos", y.photoBytes)).foregroundStyle(Theme.keep).opacity(picked == nil || picked == name(y) ? 1 : 0.4)
                BarMark(x: .value("Year", name(y)), y: .value("Videos", y.videoBytes)).foregroundStyle(Theme.video).opacity(picked == nil || picked == name(y) ? 1 : 0.4)
            }
            .chartXSelection(value: $picked)
            .chartXAxis { AxisMarks(values: labels) { v in AxisValueLabel { if let s = v.as(String.self) { Text("’" + s.suffix(2)) } } } }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine(); AxisValueLabel { if let b = v.as(Int64.self) { Text(b.fileSizeText) } } } }
            .frame(height: 170)
            HStack(spacing: Space.l) { key(tr("Photos"), Theme.keep); key(tr("Videos"), Theme.video) }
        }
    }

    /// At most eight labels, so they never run into each other.
    private var labels: [String] {
        let step = max(1, Int((Double(years.count) / 8).rounded(.up)))
        return years.enumerated().filter { (years.count - 1 - $0.offset) % step == 0 }.map { name($0.element) }
    }
    private func key(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 6) { Circle().fill(c).frame(width: 8, height: 8); Text(t) }.font(.footnote).foregroundStyle(Theme.secondaryInk)
    }
}

struct ListRow: View {
    let symbol: String
    let title: String
    let detail: String
    var trailing = ""
    var color = Theme.keep
    var body: some View {
        HStack(spacing: Space.m) {
            IconTile(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: Space.s)
            if !trailing.isEmpty { Text(trailing).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryInk) }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.secondaryInk.opacity(0.7))
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
