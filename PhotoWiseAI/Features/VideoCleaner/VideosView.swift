import PhotoWiseCore
import SwiftUI

struct VideosView: View {
    let recordingsOnly: Bool
    private enum Length: String, CaseIterable { case all = "All", long = "Over 5 min", short = "Under 10 s" }
    private enum Order: String, CaseIterable { case size = "Largest first", length = "Longest first", newest = "Newest first" }
    @Environment(AppModel.self) private var model
    @State private var videos: [IndexedPhoto]?
    @State private var length = Length.all
    @State private var order = Order.size
    @State private var opened: IndexedPhoto?

    private var shown: [IndexedPhoto] {
        let v = (videos ?? []).filter { length == .all || (length == .long ? $0.asset.duration > 300 : $0.asset.duration < 10) }
        switch order {
        case .size: return v
        case .length: return v.sorted { $0.asset.duration > $1.asset.duration }
        case .newest: return v.sorted { ($0.asset.creationDate ?? .distantPast) > ($1.asset.creationDate ?? .distantPast) }
        }
    }

    var body: some View {
        Group {
            if videos == nil { ProgressView() } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.m) {
                        Picker("Length", selection: $length) { ForEach(Length.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) } }.pickerStyle(.segmented)
                        Text("\(plural(shown.count, "video")), \(shown.reduce(Int64(0)) { $0 + $1.asset.fileSize }.fileSizeText)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryInk)
                        if !recordingsOnly, !shown.isEmpty { BackupLink() }
                        if shown.isEmpty { EmptyState(symbol: "film", title: tr("No videos here"), message: tr("Nothing in your library matches.")).padding(.top, 40) }
                        let biggest = Double(max(1, videos?.first?.asset.fileSize ?? 1))
                        ForEach(shown) { v in
                            HStack(spacing: Space.xs) {
                                Button { opened = v } label: { VideoRow(video: v, share: Double(v.asset.fileSize) / biggest) }.buttonStyle(.plain).accessibilityIdentifier("videoRow")
                                Button { Task { await model.toggle(v.id) } } label: {
                                    Image(systemName: model.isSelected(v.id) ? "xmark.circle.fill" : "circle").font(.title2)
                                        .foregroundStyle(model.isSelected(v.id) ? Theme.reject : Theme.secondaryInk).frame(width: 44, height: 44)
                                }
                                .accessibilityLabel(model.isSelected(v.id) ? "Unmark" : "Mark for deletion")
                            }
                            .padding(Space.s)
                            .background(Theme.surface, in: .rect(cornerRadius: Radius.card))
                        }
                    }
                    .padding(Space.l)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle(recordingsOnly ? "Screen recordings" : "Large videos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Menu("Sort", systemImage: "arrow.up.arrow.down") { Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) } } } }
        .task(id: model.revision) {
            do { videos = try await model.index.list(recordingsOnly ? .screenRecordings : .videosBySize, limit: 20_000) } catch { model.report(error) }
        }
        .sheet(item: $opened) { VideoDetailView(video: $0) }
    }
}

private struct VideoRow: View {
    let video: IndexedPhoto
    let share: Double
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Space.m) {
            ContactFrame(asset: video.asset, mark: model.isSelected(video.id) ? .reject : .none).frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.asset.sizeText).font(.smallFigure).lineLimit(1).minimumScaleFactor(0.7)
                Capsule().fill(Theme.sunken).frame(height: 5)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Theme.video).frame(width: max(4, g.size.width * share)) } }
                Text([video.asset.resolutionName, video.asset.bitrateMbps.map { tr("\(Int($0.rounded())) Mbps") }].compactMap { $0 }.joined(separator: ", "))
                Text(video.asset.dateText)
            }
            .font(.caption).foregroundStyle(Theme.secondaryInk)
        }
        .foregroundStyle(Theme.ink)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(video.asset.accessibilityText)
        .accessibilityAddTraits(.isButton)
    }
}

private struct VideoDetailView: View {
    let video: IndexedPhoto
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var frames: [UIImage]?
    @State private var download = 0
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VideoStage(asset: video.asset).frame(height: 320).clipShape(.rect(cornerRadius: Radius.photo))
                    if let frames {
                        HStack(spacing: 2) {
                            ForEach(frames.indices, id: \.self) { i in
                                Color.clear.aspectRatio(0.9, contentMode: .fit).overlay { Image(uiImage: frames[i]).resizable().interpolation(.high).scaledToFill() }.clipped()
                            }
                        }
                        .clipShape(.rect(cornerRadius: Radius.photo)).accessibilityElement().accessibilityLabel("Frames from the video").accessibilityIdentifier("frameStrip")
                    } else if isLoading { ProgressView().frame(maxWidth: .infinity) } else {
                        Button("Load frames from iCloud") { download += 1 }.buttonStyle(QuietButtonStyle(color: Theme.keep))
                    }
                    Card {
                        LabeledContent("Size", value: video.asset.sizeText)
                        LabeledContent("Length", value: video.asset.durationText)
                        LabeledContent("Resolution", value: "\(video.asset.resolutionName), \(video.asset.dimensionsText)")
                        if let b = video.asset.bitrateMbps { LabeledContent("Bit rate", value: tr("\(b.formatted(.number.precision(.fractionLength(1)))) Mbps")) }
                        LabeledContent("Recorded", value: video.asset.dateText)
                        LabeledContent("Original", value: video.asset.isCloudOnly.map { $0 ? tr("In iCloud when last checked") : tr("On this iPhone when last checked") } ?? tr("Not checked"))
                    }
                    Button(model.isSelected(video.id) ? "Unmark" : "Mark for deletion") { Task { await model.toggle(video.id) } }
                        .buttonStyle(QuietButtonStyle(color: model.isSelected(video.id) ? Theme.ink : Theme.reject))
                }
                .padding(Space.l)
            }
            .screenBackground()
            .foregroundStyle(Theme.ink)
            .navigationTitle("Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: download) {
            isLoading = true
            frames = await AssetImages.shared.frames(for: video.asset, edge: 360, allowNetwork: download > 0)
            isLoading = false
        }
    }
}
