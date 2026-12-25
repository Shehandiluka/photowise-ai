import PhotoWiseCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var query = LibraryQuery()

    var body: some View {
        Group {
            if !model.access.canRead {
                ScrollView { AccessNeeded().padding(Space.l) }
            } else if !model.hasLoaded {
                ScrollView { Skeleton().padding(Space.l) }
            } else if model.stats.totalAssets == 0 {
                ScrollView { ScanCard().padding(Space.l) }
            } else {
                PhotoGrid(query: $query, showsControls: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground(isWide: true)
        .foregroundStyle(Theme.ink)
        .navigationTitle("Library")
        .toolbarTitleDisplayMode(.inlineLarge)
        .searchable(text: $query.search, prompt: "Food, 2023, screenshots")
        .searchSuggestions {
            if query.search.isEmpty {
                ForEach(PhotoCategory.allCases.filter { (model.categories[$0]?.count ?? 0) > 0 }) { c in Text(trCore(c.title)).searchCompletion(c.title) }
            }
        }
    }
}

/// Every photo grid in the app: Library, screenshots, blurry photos, one category, items not checked.
struct PhotoGrid: View {
    @Binding var query: LibraryQuery
    var filter: AssetFilter?
    var showsControls = false
    var emptyMessage = tr("Nothing matches.")
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.horizontalSizeClass) private var width
    @State private var photos: [IndexedPhoto]?
    @State private var total: (count: Int, bytes: Int64) = (0, 0)
    @State private var isSelecting = false
    @State private var opened: Opened?
    @State private var limit = 600
    @State private var downloads = 0

    private struct Opened: Identifiable { let id: String }
    private struct Load: Hashable { let query: LibraryQuery, filter: AssetFilter?, revision: Int, limit: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if showsControls { chips }
                status
                if let photos {
                    if photos.isEmpty { EmptyState(symbol: "magnifyingglass", title: tr("Nothing here"), message: message).padding(.top, 40) } else { grid(photos) }
                } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 80) }
            }
            .padding(.vertical, Space.s)
        }
        .toolbar { controls }
        .task(id: Load(query: query, filter: filter, revision: model.revision, limit: limit)) {
            // Typing changes the query with every letter, so wait for a pause.
            if !query.search.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            do {
                let f = filter ?? .library(query)
                photos = try await model.index.list(f, limit: limit)
                total = try await model.index.totals(f)
            } catch { model.report(error) }
        }
        .task {
            while !Task.isCancelled {
                let n = AssetImages.shared.downloads.count
                if n != downloads { downloads = n }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
        .fullScreenCover(item: $opened) { PhotoViewer(photos: photos ?? [], start: $0.id) }
    }

    private var message: String {
        let unknown = LibraryQuery.parse(query.search).unknown
        return unknown.isEmpty ? emptyMessage : tr("PhotoWise can search by category, month, year and type, not for “\(unknown.joined(separator: " "))”.")
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(plural(total.count, "item")), \(total.bytes.fileSizeText)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
            if isSelecting { Text("Tap to mark for deletion.").font(.footnote).foregroundStyle(Theme.secondaryInk) }
            if downloads > 0 { Label("Loading \(plural(downloads, "preview")) from iCloud", systemImage: "icloud.and.arrow.down").font(.footnote).foregroundStyle(Theme.secondaryInk) }
        }
        .padding(.horizontal, Space.l)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(LibraryQuery.Media.allCases) { m in chip(trCore(m.title), query.media == m) { query.media = m } }
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 22)
                ForEach(PhotoCategory.allCases.filter { (model.categories[$0]?.count ?? 0) > 0 }) { c in
                    chip("\(trCore(c.title)) \((model.categories[c]?.count ?? 0).formatted())", query.category == c) { query.category = query.category == c ? nil : c }
                }
            }
            .padding(.horizontal, Space.l)
        }
    }

    private func chip(_ title: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(isOn ? .semibold : .regular)).foregroundStyle(isOn ? Theme.onAccent : Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 36).background(isOn ? Theme.keep : Theme.surface, in: .capsule).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ToolbarContentBuilder
    private var controls: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("View options", systemImage: "line.3.horizontal.decrease") {
                @Bindable var settings = settings
                Picker("Photos per row", selection: $settings.gridColumns) { ForEach([2, 3, 4, 5], id: \.self) { Text("\($0) per row").tag($0) } }
                if showsControls {
                    Picker("Order", selection: $query.order) { ForEach(LibraryQuery.Order.allCases) { Text(trCore($0.title)).tag($0) } }
                    Section("Show only") {
                        ForEach(LibraryQuery.Fact.allCases) { f in
                            Toggle(trCore(f.title), isOn: Binding { query.facts.contains(f) } set: { if $0 { query.facts.insert(f) } else { query.facts.remove(f) } })
                        }
                    }
                    if query.isFiltered { Button("Clear filters", systemImage: "xmark") { let o = query.order; query = LibraryQuery(); query.order = o } }
                }
            }
            if photos?.isEmpty == false { Button(isSelecting ? "Done" : "Select") { withAnimation(Motion.quick) { isSelecting.toggle() } } }
        }
    }

    private func grid(_ photos: [IndexedPhoto]) -> some View {
        LazyVGrid(columns: photoColumns(settings.gridColumns * (width == .regular ? 2 : 1)), spacing: 2) {
            ForEach(photos) { p in
                Button {
                    if isSelecting { Task { await model.toggle(p.id) } } else { opened = Opened(id: p.id) }
                } label: {
                    AssetPicture(asset: p.asset)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { if model.isSelected(p.id) { Color.black.opacity(0.35) } }
                        .overlay { PencilOverlay(mark: model.isSelected(p.id) ? .reject : .none, width: settings.gridColumns > 3 ? 3 : 5) }
                        .overlay(alignment: .bottomLeading) { AssetBadges(asset: p.asset).padding(5) }
                        .animation(Motion.quick, value: model.isSelected(p.id))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(p.asset.accessibilityText)
                .accessibilityValue(model.isSelected(p.id) ? "Marked for deletion" : "")
                .accessibilityIdentifier("gridCell")
                .onAppear { if p.id == photos.last?.id, photos.count == limit { limit += 600 } }
            }
        }
    }
}

/// A fixed grid for one kind of clutter.
struct PhotoGridView: View {
    enum Kind: Hashable { case screenshots, blurry, category(PhotoCategory), skipped }
    let kind: Kind
    @Environment(AppModel.self) private var model
    @State private var query = LibraryQuery()

    private var filter: AssetFilter {
        switch kind {
        case .screenshots: return .screenshots
        case .blurry: return .blurry
        case .category(let c): return .category(c)
        case .skipped: return .skipped
        }
    }
    private var title: String {
        switch kind {
        case .screenshots: return tr("Screenshots")
        case .blurry: return tr("Blurry photos")
        case .category(let c): return trCore(c.title)
        case .skipped: return tr("Not checked yet")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            intro
            PhotoGrid(query: $query, filter: filter, emptyMessage: kind == .blurry ? tr("No photo looked soft across its whole frame.") : kind == .skipped ? tr("Everything PhotoWise can see has been checked.") : tr("Nothing in this group."))
        }
        .screenBackground(isWide: true)
        .foregroundStyle(Theme.ink)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var intro: some View {
        switch kind {
        case .blurry:
            Notice(symbol: "heart.text.square", text: tr("Sharpness isn’t the same as value. A soft photo can still be the one you want."), color: Theme.keep).padding([.horizontal, .top], Space.l)
        case .skipped:
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(model.stats.skipReasons.sorted { $0.value > $1.value }, id: \.key) { r, n in
                    Notice(symbol: r == .cloudOnly ? "icloud" : "exclamationmark.triangle", text: "\(plural(n, "item")): \(trCore(r.explanation))")
                }
                Button("Try these again") { model.startScan() }.buttonStyle(QuietButtonStyle(color: Theme.keep)).disabled(model.isScanning || model.stats.skipped == 0)
            }
            .padding([.horizontal, .top], Space.l)
        default: EmptyView()
        }
    }
}

/// Full screen, swiping from one item to the next. Only the visible item and its neighbours are loaded.
struct PhotoViewer: View {
    let photos: [IndexedPhoto]
    let start: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current: String?
    @State private var zoom = ZoomState()
    @State private var showsDetails = false

    private var photo: IndexedPhoto? { photos.first { $0.id == (current ?? start) } }

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(photos) { p in
                        Group {
                            if p.asset.kind == .video { VideoStage(asset: p.asset) } else { ZoomableAsset(asset: p.asset, zoom: p.id == (current ?? start) ? zoom : ZoomState()) }
                        }
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(p.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
            .scrollDisabled(zoom.scale > 1)
            .background(.black)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .onAppear { if current == nil { current = start } }
            .onChange(of: current) { zoom.reset() }
            .navigationTitle(photo?.asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsDetails) { if let photo { PhotoDetails(photo: photo).presentationDetents([.medium, .large]) } }
    }

    @ViewBuilder
    private var bar: some View {
        if let photo {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(photo.asset.sizeText).font(.subheadline.weight(.semibold))
                    Text(photo.asset.kind == .video ? "\(photo.asset.dimensionsText), \(photo.asset.durationText)" : photo.asset.dimensionsText).font(.caption)
                }
                .monospacedDigit().accessibilityElement(children: .combine)
                Spacer()
                Button("Details") { showsDetails = true }.font(.subheadline.weight(.semibold)).frame(minWidth: 60, minHeight: 44)
                Button(model.isSelected(photo.id) ? "Unmark" : "Mark") { Task { await model.toggle(photo.id) } }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(model.isSelected(photo.id) ? .black : .white).padding(.horizontal, 16).frame(minHeight: 44)
                    .background(model.isSelected(photo.id) ? AnyShapeStyle(Theme.reject) : AnyShapeStyle(Color.white.opacity(0.18)), in: .capsule)
                    .accessibilityLabel(model.isSelected(photo.id) ? "Unmark" : "Mark for deletion")
            }
            .foregroundStyle(.white).padding(.horizontal, Space.l).padding(.vertical, Space.s).background(Color(white: 0.09))
        }
    }
}

struct PhotoDetails: View {
    let photo: IndexedPhoto
    @Environment(AppModel.self) private var model
    @State private var category: PhotoCategory?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Card {
                    LabeledContent("Taken", value: photo.asset.dateText)
                    LabeledContent("Dimensions", value: photo.asset.dimensionsText)
                    if photo.asset.kind == .video {
                        LabeledContent("Length", value: photo.asset.durationText)
                        if let b = photo.asset.bitrateMbps { LabeledContent("Bit rate", value: tr("\(b.formatted(.number.precision(.fractionLength(1)))) Mbps")) }
                    }
                    LabeledContent("Size", value: photo.asset.sizeText)
                    LabeledContent("Original", value: photo.asset.isCloudOnly.map { $0 ? tr("In iCloud when last checked") : tr("On this iPhone when last checked") } ?? tr("Not checked"))
                    if photo.asset.isFavorite { LabeledContent("Favorite", value: tr("Yes")) }
                    if photo.category != nil || category != nil {
                        Picker("Category", selection: Binding { category ?? photo.category ?? .other } set: { new in
                            category = new
                            Task {
                                do { try await model.index.correctCategory(new, for: photo.id); await model.refresh() } catch { model.report(error) }
                            }
                        }) {
                            ForEach(PhotoCategory.allCases) { Text(trCore($0.title)).tag($0) }
                        }
                        .tint(Theme.keep)
                    }
                }
                if let q = photo.quality { QualityCard(report: q) }
            }
            .padding(Space.l)
        }
        .screenBackground().foregroundStyle(Theme.ink)
    }
}

struct QualityCard: View {
    let report: QualityReport
    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text("Technical quality").font(.headline)
                Spacer()
                Text(trCore(report.grade.title)).font(.headline).foregroundStyle(report.overall >= 40 ? Theme.keep : Theme.caution)
            }
            bar(tr("Sharpness"), report.sharpness)
            bar(tr("Exposure"), report.exposure)
            bar(tr("Contrast"), report.contrast)
            LabeledContent("Resolution", value: tr("\(trCore(report.resolutionLabel)), \(report.megapixels.formatted(.number.precision(.fractionLength(1)))) MP")).font(.subheadline)
            ForEach(report.findings, id: \.self) { Text(trCore($0.explanation)).font(.footnote).foregroundStyle(Theme.secondaryInk) }
        }
    }

    private func bar(_ name: String, _ value: Int?) -> some View {
        VStack(spacing: 4) {
            LabeledContent(name, value: value.map { "\($0)/100" } ?? tr("Not judged")).font(.subheadline.monospacedDigit())
            ProgressView(value: Double(value ?? 0), total: 100).tint(Theme.keep).accessibilityHidden(true)
        }
    }
}
