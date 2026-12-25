import AVKit
import PhotoWiseCore
import SwiftUI

/// Shared zoom and pan, so two photos can be inspected at exactly the same spot.
@MainActor @Observable
final class ZoomState {
    var scale: CGFloat = 1
    var offset: CGSize = .zero
    @ObservationIgnored fileprivate var baseScale: CGFloat = 1
    @ObservationIgnored fileprivate var baseOffset: CGSize = .zero

    func reset() {
        scale = 1; offset = .zero; baseScale = 1; baseOffset = .zero
    }
    fileprivate func settle() {
        if scale <= 1.02 { reset() } else { baseScale = scale; baseOffset = offset }
    }
}

/// A picture or video that can be zoomed and moved. Loads the full-screen quality level, from iCloud if need be.
struct ZoomableAsset: View {
    let asset: PhotoAssetRecord
    let zoom: ZoomState
    /// Off while a pager needs the horizontal swipe.
    var level = ImageLevel.full

    var body: some View {
        GeometryReader { geo in
            AssetPicture(asset: asset, level: level, fills: false, explains: true)
                .scaleEffect(zoom.scale)
                .offset(zoom.offset)
                .frame(width: geo.size.width, height: geo.size.height)
                .background(.black)
                .clipped()
                .contentShape(.rect)
                .gesture(magnify(in: geo.size))
                .simultaneousGesture(pan(in: geo.size), including: zoom.scale > 1 ? .all : .subviews)
                .onTapGesture(count: 2) {
                    withAnimation(Motion.standard) {
                        if zoom.scale > 1 { zoom.reset() } else { zoom.scale = 3; zoom.settle() }
                    }
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(asset.accessibilityText)
        .accessibilityAddTraits(.isImage)
        .accessibilityZoomAction { action in
            zoom.scale = action.direction == .zoomIn ? min(8, zoom.scale + 1) : max(1, zoom.scale - 1)
            zoom.settle()
        }
    }

    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                zoom.scale = min(8, max(1, zoom.baseScale * v.magnification))
                zoom.offset = limit(zoom.offset, in: size)
            }
            .onEnded { _ in withAnimation(Motion.quick) { zoom.settle() } }
    }

    private func pan(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { v in
                zoom.offset = limit(CGSize(width: zoom.baseOffset.width + v.translation.width, height: zoom.baseOffset.height + v.translation.height), in: size)
            }
            .onEnded { _ in zoom.settle() }
    }

    private func limit(_ o: CGSize, in size: CGSize) -> CGSize {
        let x = size.width * (zoom.scale - 1) / 2, y = size.height * (zoom.scale - 1) / 2
        return CGSize(width: min(x, max(-x, o.width)), height: min(y, max(-y, o.height)))
    }
}

/// Plays a video on request, and says what is happening while it comes from iCloud.
struct VideoStage: View {
    let asset: PhotoAssetRecord
    @State private var player: AVPlayer?
    @State private var progress: Double?
    @State private var problem: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black
            if let player { VideoPlayer(player: player) } else {
                AssetPicture(asset: asset, level: .review, fills: false)
                if let problem {
                    VStack(spacing: Space.s) {
                        Text(problem).multilineTextAlignment(.center)
                        Button("Try again") { play() }.buttonStyle(.borderedProminent).tint(Theme.keep)
                    }
                    .font(.footnote).foregroundStyle(.white).padding(Space.m).background(.black.opacity(0.65), in: .rect(cornerRadius: Radius.control))
                } else if task != nil {
                    VStack(spacing: Space.s) {
                        ProgressView().tint(.white)
                        Text(progress.map { tr("Loading from iCloud, \($0.formatted(.percent.precision(.fractionLength(0))))") } ?? tr("Loading"))
                        Button("Cancel") { stop() }.font(.footnote.weight(.semibold))
                    }
                    .font(.footnote).foregroundStyle(.white).padding(Space.m).background(.black.opacity(0.65), in: .rect(cornerRadius: Radius.control))
                } else {
                    Button { play() } label: {
                        Image(systemName: "play.fill").font(.title).foregroundStyle(.white).frame(width: 68, height: 68).background(.black.opacity(0.55), in: .circle)
                    }
                    .accessibilityLabel("Play").accessibilityIdentifier("playVideo")
                }
            }
        }
        .onDisappear { stop(); player?.pause(); player = nil }
    }

    private func stop() {
        task?.cancel()
        task = nil
        progress = nil
    }

    private func play() {
        problem = nil
        task = Task {
            do {
                let item = try await AssetImages.shared.playerItem(for: asset.id) { p in Task { @MainActor in progress = p < 1 ? p : nil } }
                guard !Task.isCancelled else { return }
                player = AVPlayer(playerItem: item)
                player?.play()
            } catch is CancellationError { return } catch PictureError.offline {
                problem = tr("You’re offline, and this video is in iCloud.")
            } catch PictureError.missing {
                problem = tr("This video is no longer in your library.")
            } catch { problem = tr("Photos couldn’t load this video.") }
            task = nil
        }
    }
}

struct CompareView: View {
    let group: ReviewGroup
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = ZoomState()
    @State private var left = 0
    @State private var right = 1
    @State private var single = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 2) {
                pane(left)
                if !single, group.items.count > 1 { pane(right) }
                strip
            }
            .background(.black)
            .navigationTitle(single ? "Full screen" : "Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(single ? "Compare two" : "One at a time", systemImage: single ? "rectangle.split.1x2" : "rectangle") {
                        zoom.reset()
                        withAnimation(.snappy) { single.toggle() }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            // Start with the recommended photo on top and its closest rival below.
            left = group.items.firstIndex { $0.id == group.group.recommendedKeepIdentifier } ?? 0
            right = left == 0 ? 1 : 0
        }
    }

    private func pane(_ i: Int) -> some View {
        let item = group.items[min(i, group.items.count - 1)]
        return Group {
            if item.asset.kind == .video { VideoStage(asset: item.asset).id(item.id) } else { ZoomableAsset(asset: item.asset, zoom: zoom, level: .full).id(item.id) }
        }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(alignment: .center, spacing: Space.m) {
                    Metrics(item: item, isRecommended: item.id == group.group.recommendedKeepIdentifier)
                    Spacer(minLength: 0)
                    Button {
                        Task { await model.toggle(item.id) }
                    } label: {
                        Text(model.isSelected(item.id) ? "Unmark" : "Mark")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(model.isSelected(item.id) ? .black : .white).padding(.horizontal, 16).frame(minHeight: 44)
                            .background(model.isSelected(item.id) ? AnyShapeStyle(Theme.reject) : AnyShapeStyle(Color.white.opacity(0.18)), in: .capsule)
                    }
                    .accessibilityLabel(model.isSelected(item.id) ? "Unmark" : "Mark for deletion")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, Space.m).padding(.vertical, 6)
                .background(Color(white: 0.09))
            }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(group.items.enumerated()), id: \.element.id) { i, item in
                    Button {
                        zoom.reset()
                        if single { left = i } else if i != left { right = i }
                    } label: {
                        ContactFrame(asset: item.asset, mark: model.isSelected(item.id) ? .reject : .none)
                            .frame(width: 56, height: 56)
                            .overlay { if i == left || (!single && i == right) { RoundedRectangle(cornerRadius: Theme.frameCorner).stroke(.white, lineWidth: 2) } }
                    }
                    .accessibilityLabel("Show \(item.asset.accessibilityText)")
                }
            }
            .padding(8)
        }
        .frame(height: 72)
    }
}

private struct Metrics: View {
    let item: ReviewItem
    let isRecommended: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(item.asset.sizeText).font(.subheadline.weight(.semibold))
                if item.asset.isFavorite { Image(systemName: "heart.fill").accessibilityLabel("Favorite") }
                if isRecommended { Text("Recommended").font(.caption.weight(.semibold)).foregroundStyle(Theme.keep) }
            }
            Text(item.asset.kind == .video ? "\(item.asset.dimensionsText), \(item.asset.durationText)" : item.asset.dimensionsText)
            Text(item.quality.map { tr("\(item.asset.dateText), sharpness \($0.sharpness.map(String.init) ?? tr("not judged"))") } ?? item.asset.dateText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .combine)
    }
}
