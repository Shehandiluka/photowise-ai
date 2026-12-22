import PhotoWiseCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    private var filled: [PhotoCategory] { PhotoCategory.allCases.filter { (model.categories[$0]?.count ?? 0) > 0 } }

    var body: some View {
        Group {
            if !model.access.canRead {
                ScrollView { AccessNeeded().padding(16) }
            } else if !model.hasLoaded {
                ProgressView()
            } else if model.stats.totalAssets == 0 {
                EmptyState(symbol: "photo.on.rectangle", title: "No photos yet", message: "Your library appears here after the first scan.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if filled.isEmpty {
                            Notice(symbol: "tag.slash", text: model.settings.classifyPhotos ? "Categories appear once the scan has looked at your photos." : "Categories are turned off in Settings.")
                        }
                        ForEach(filled) { c in
                            NavigationLink(value: Route.category(c)) { CategoryRow(category: c, count: model.categories[c]?.count ?? 0) }.buttonStyle(.plain)
                        }
                        Text("Categories come from an on-device model and are sometimes wrong. Open a photo to correct it.")
                            .font(.footnote).foregroundStyle(Theme.secondaryInk).padding(.top, 6)
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .navigationTitle("Library")
    }
}

private struct CategoryRow: View {
    let category: PhotoCategory
    let count: Int
    @Environment(AppModel.self) private var model
    @State private var samples: [IndexedPhoto] = []

    var body: some View {
        Card {
            HStack {
                Text(category.title).font(.headline)
                Spacer()
                Text(count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryInk)
            }
            .foregroundStyle(Theme.ink)
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { i in
                    Group {
                        if samples.indices.contains(i) { ContactFrame(asset: samples[i].asset, pixels: 240) } else { Color.clear }
                    }
                    .aspectRatio(1, contentMode: .fit)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.title), \(plural(count, "photo"))")
        .task(id: model.revision) { samples = (try? await model.index.list(.category(category), limit: 4)) ?? [] }
    }
}

/// A grid for one kind of clutter or category. Tapping opens a photo; Select mode marks.
struct PhotoGridView: View {
    enum Kind: Hashable { case screenshots, blurry, category(PhotoCategory), skipped }
    let kind: Kind
    @Environment(AppModel.self) private var model
    @State private var photos: [IndexedPhoto]?
    @State private var isSelecting = false
    @State private var opened: IndexedPhoto?
    @State private var limit = 600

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
        case .screenshots: return "Screenshots"
        case .blurry: return "Blurry photos"
        case .category(let c): return c.title
        case .skipped: return "Not checked"
        }
    }

    var body: some View {
        Group {
            if let photos {
                if photos.isEmpty { EmptyState(symbol: "checkmark.circle", title: "Nothing here", message: emptyMessage) } else { grid(photos) }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if kind != .skipped, photos?.isEmpty == false { Button(isSelecting ? "Done" : "Select") { isSelecting.toggle() } } }
        .task(id: "\(model.revision)-\(limit)") {
            do { photos = try await model.index.list(filter, limit: limit) } catch { model.report(error) }
        }
        .sheet(item: $opened) { PhotoDetailView(photo: $0) }
    }

    private var emptyMessage: String {
        switch kind {
        case .blurry: return "No photo looked soft across its whole frame."
        case .skipped: return "Every item PhotoWise can see has been checked."
        default: return "Nothing in this group."
        }
    }

    @ViewBuilder
    private func intro() -> some View {
        switch kind {
        case .blurry:
            Notice(symbol: "heart.text.square", text: "Sharpness isn’t the same as value. A soft photo can still be the one you want.", color: Theme.keep)
        case .skipped:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.stats.skipReasons.sorted { $0.value > $1.value }, id: \.key) { r, n in
                    Notice(symbol: r == .cloudOnly ? "icloud" : "exclamationmark.triangle", text: "\(plural(n, "item")): \(r.explanation)")
                }
                Text("PhotoWise doesn’t download originals from iCloud. Open an item in Photos to bring it onto this iPhone, then scan again.").font(.footnote).foregroundStyle(Theme.secondaryInk)
            }
        default: EmptyView()
        }
    }

    private func grid(_ photos: [IndexedPhoto]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                intro()
                if isSelecting { Text("Tap photos to mark them for deletion.").font(.footnote).foregroundStyle(Theme.secondaryInk) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 4)], spacing: 4) {
                    ForEach(photos) { p in
                        Button {
                            if isSelecting { Task { await model.toggle(p.id) } } else { opened = p }
                        } label: {
                            ContactFrame(asset: p.asset, mark: model.isSelected(p.id) ? .reject : .none, pixels: 320)
                                .aspectRatio(1, contentMode: .fit)
                                .animation(.snappy(duration: 0.2), value: model.isSelected(p.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(p.asset.accessibilityText)
                        .accessibilityValue(model.isSelected(p.id) ? "Marked for deletion" : "")
                        .onAppear { if p.id == photos.last?.id, photos.count == limit { limit += 600 } }
                    }
                }
            }
            .padding(16)
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }
}

struct PhotoDetailView: View {
    let photo: IndexedPhoto
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = ZoomState()
    @State private var category: PhotoCategory?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ZoomableAsset(asset: photo.asset, zoom: zoom)
                        .frame(height: 380)
                        .clipShape(.rect(cornerRadius: Theme.frameCorner))
                    if let q = photo.quality { QualityCard(report: q) }
                    Card {
                        LabeledContent("Taken", value: photo.asset.dateText)
                        LabeledContent("Dimensions", value: photo.asset.dimensionsText)
                        LabeledContent("Size", value: photo.asset.sizeText)
                        if photo.asset.isFavorite { LabeledContent("Favorite", value: "Yes") }
                        if photo.category != nil || category != nil {
                            Picker("Category", selection: Binding { category ?? photo.category ?? .other } set: { new in
                                category = new
                                Task {
                                    do { try await model.index.correctCategory(new, for: photo.id); await model.refresh() } catch { model.report(error) }
                                }
                            }) {
                                ForEach(PhotoCategory.allCases) { Text($0.title).tag($0) }
                            }
                            .tint(Theme.keep)
                        }
                    }
                    Button(model.isSelected(photo.id) ? "Unmark" : "Mark for deletion") { Task { await model.toggle(photo.id) } }
                        .buttonStyle(QuietButtonStyle(color: model.isSelected(photo.id) ? Theme.ink : Theme.reject))
                }
                .padding(16)
            }
            .screenBackground()
            .foregroundStyle(Theme.ink)
            .navigationTitle("Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct QualityCard: View {
    let report: QualityReport
    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text("Technical quality").font(.headline)
                Spacer()
                Text(report.grade.title).font(.headline).foregroundStyle(report.overall >= 40 ? Theme.keep : Theme.caution)
            }
            bar("Sharpness", report.sharpness)
            bar("Exposure", report.exposure)
            bar("Contrast", report.contrast)
            LabeledContent("Resolution", value: "\(report.resolutionLabel), \(report.megapixels.formatted(.number.precision(.fractionLength(1)))) MP").font(.subheadline)
            ForEach(report.findings, id: \.self) { Text($0.explanation).font(.footnote).foregroundStyle(Theme.secondaryInk) }
        }
    }

    private func bar(_ name: String, _ value: Int?) -> some View {
        VStack(spacing: 4) {
            LabeledContent(name, value: value.map { "\($0)/100" } ?? "Not judged").font(.subheadline.monospacedDigit())
            ProgressView(value: Double(value ?? 0), total: 100).tint(Theme.keep).accessibilityHidden(true)
        }
    }
}
