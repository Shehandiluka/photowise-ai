import AVKit
import PhotoWiseCore
import SwiftUI

struct VideosView: View {
    private enum Sort: String, CaseIterable { case all = "All", long = "Over 5 min", recordings = "Screen recordings" }
    @Environment(AppModel.self) private var model
    @State private var videos: [IndexedPhoto]?
    @State private var sort = Sort.all
    @State private var opened: IndexedPhoto?

    private var shown: [IndexedPhoto] {
        switch sort {
        case .all: return videos ?? []
        case .long: return (videos ?? []).filter { $0.asset.duration > 300 }
        case .recordings: return (videos ?? []).filter(\.asset.isScreenRecording)
        }
    }

    var body: some View {
        Group {
            if videos == nil { ProgressView() } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Picker("Show", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                        if shown.isEmpty {
                            EmptyState(symbol: "film", title: "No videos here", message: "Nothing in your library matches.").padding(.top, 60)
                        }
                        ForEach(shown) { v in
                            HStack(spacing: 12) {
                                Button { opened = v } label: { VideoRow(video: v, share: Double(v.asset.fileSize) / Double(max(1, videos?.first?.asset.fileSize ?? 1))) }
                                    .buttonStyle(.plain)
                                Button { Task { await model.toggle(v.id) } } label: {
                                    Image(systemName: model.isSelected(v.id) ? "xmark.circle.fill" : "circle").font(.title2)
                                        .foregroundStyle(model.isSelected(v.id) ? Theme.reject : Theme.secondaryInk).frame(width: 44, height: 44)
                                }
                                .accessibilityLabel(model.isSelected(v.id) ? "Unmark" : "Mark for deletion")
                            }
                            .padding(10)
                            .background(Theme.surface, in: .rect(cornerRadius: Theme.corner))
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Large videos")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) {
            do { videos = try await model.index.list(.videosBySize, limit: 5000) } catch { model.report(error) }
        }
        .sheet(item: $opened) { VideoDetailView(video: $0) }
    }
}

private struct VideoRow: View {
    let video: IndexedPhoto
    let share: Double
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            ContactFrame(asset: video.asset, mark: model.isSelected(video.id) ? .reject : .none, pixels: 240).frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.asset.sizeText).font(.smallFigure)
                Capsule().fill(Theme.sunken).frame(height: 5)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Theme.video).frame(width: max(4, g.size.width * share)) } }
                Text([video.asset.resolutionName, video.asset.bitrateMbps.map { "\(Int($0.rounded())) Mbps" }, video.asset.isScreenRecording ? "screen recording" : nil].compactMap { $0 }.joined(separator: ", "))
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
    @State private var player: AVPlayer?
    @State private var frames: [UIImage] = []
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ZStack {
                        if let player { VideoPlayer(player: player) } else {
                            AssetThumbnail(id: video.id, pixels: 900)
                            Button {
                                isLoading = true
                                Task {
                                    if let item = await AssetImages.shared.playerItem(for: video.id) { player = AVPlayer(playerItem: item); player?.play() }
                                    isLoading = false
                                }
                            } label: {
                                Group { if isLoading { ProgressView().tint(.white) } else { Image(systemName: "play.fill") } }
                                    .font(.title).foregroundStyle(.white).frame(width: 72, height: 72).background(.black.opacity(0.55), in: .circle)
                            }
                            .accessibilityLabel("Play")
                        }
                    }
                    .frame(height: 280)
                    .clipShape(.rect(cornerRadius: Theme.frameCorner))
                    if !frames.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(frames.indices, id: \.self) { i in
                                Color.clear.aspectRatio(1, contentMode: .fit).overlay { Image(uiImage: frames[i]).resizable().scaledToFill() }.clipped()
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    Card {
                        LabeledContent("Size", value: video.asset.sizeText)
                        LabeledContent("Length", value: video.asset.durationText)
                        LabeledContent("Resolution", value: "\(video.asset.resolutionName), \(video.asset.dimensionsText)")
                        if let b = video.asset.bitrateMbps { LabeledContent("Bit rate", value: "\(b.formatted(.number.precision(.fractionLength(1)))) Mbps") }
                        LabeledContent("Recorded", value: video.asset.dateText)
                    }
                    Button(model.isSelected(video.id) ? "Unmark" : "Mark for deletion") { Task { await model.toggle(video.id) } }
                        .buttonStyle(QuietButtonStyle(color: model.isSelected(video.id) ? Theme.ink : Theme.reject))
                }
                .padding(16)
            }
            .screenBackground()
            .foregroundStyle(Theme.ink)
            .navigationTitle("Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { frames = await AssetImages.shared.frames(for: video.id, count: 5) }
        .onDisappear { player?.pause() }
    }
}
