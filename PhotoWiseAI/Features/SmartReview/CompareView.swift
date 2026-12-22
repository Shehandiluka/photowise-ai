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

struct ZoomableAsset: View {
    let asset: PhotoAssetRecord
    let zoom: ZoomState
    @State private var image: UIImage?
    @State private var download: Double?
    @State private var failed = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .scaleEffect(zoom.scale)
                        .offset(zoom.offset)
                } else if failed {
                    Label("Can’t load this photo right now", systemImage: "icloud.slash").foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
                if let download {
                    Label("Downloading from iCloud \(download.formatted(.percent.precision(.fractionLength(0))))", systemImage: "icloud.and.arrow.down")
                        .font(.caption).padding(8).background(.ultraThinMaterial, in: .capsule)
                        .frame(maxHeight: .infinity, alignment: .top).padding(8)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(.rect)
            .gesture(magnify(in: geo.size))
            .simultaneousGesture(pan(in: geo.size), including: zoom.scale > 1 ? .all : .subviews)
            .onTapGesture(count: 2) {
                withAnimation(.snappy) {
                    if zoom.scale > 1 { zoom.reset() } else { zoom.scale = 3; zoom.settle() }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(asset.accessibilityText)
        .accessibilityAddTraits(.isImage)
        .accessibilityZoomAction { action in
            zoom.scale = action.direction == .zoomIn ? min(8, zoom.scale + 1) : max(1, zoom.scale - 1)
            zoom.settle()
        }
        .task(id: asset.id) {
            image = nil; failed = false
            for await update in AssetImages.shared.images(for: asset.id, pixels: 2400, fill: false, allowNetwork: true) {
                switch update {
                case .image(let i, let final): image = i; if final { download = nil }
                case .downloading(let p): download = p < 1 ? p : nil
                case .unavailable: failed = image == nil; download = nil
                }
            }
        }
    }

    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                zoom.scale = min(8, max(1, zoom.baseScale * v.magnification))
                zoom.offset = limit(zoom.offset, in: size)
            }
            .onEnded { _ in withAnimation(.snappy) { zoom.settle() } }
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
        return ZoomableAsset(asset: item.asset, zoom: zoom)
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 12) {
                    Metrics(item: item, isRecommended: item.id == group.group.recommendedKeepIdentifier)
                    Spacer(minLength: 0)
                    Button {
                        Task { await model.toggle(item.id) }
                    } label: {
                        Label(model.isSelected(item.id) ? "Unmark" : "Mark", systemImage: model.isSelected(item.id) ? "arrow.uturn.backward" : "xmark")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44)
                            .background(model.isSelected(item.id) ? AnyShapeStyle(Theme.reject) : AnyShapeStyle(.ultraThinMaterial), in: .capsule)
                    }
                    .accessibilityLabel(model.isSelected(item.id) ? "Unmark" : "Mark for deletion")
                }
                .foregroundStyle(.white)
                .padding(12)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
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
                        ContactFrame(asset: item.asset, mark: model.isSelected(item.id) ? .reject : .none, pixels: 160)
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
        VStack(alignment: .leading, spacing: 2) {
            if isRecommended { Label("Recommended", systemImage: "circle.dashed").font(.caption.weight(.semibold)).foregroundStyle(Theme.keep) }
            HStack(spacing: 6) {
                Text(item.asset.sizeText).font(.subheadline.weight(.semibold))
                if item.asset.isFavorite { Image(systemName: "heart.fill").accessibilityLabel("Favorite") }
            }
            Text(item.asset.dimensionsText)
            Text(item.asset.dateText)
            if let q = item.quality { Text("Sharpness \(q.sharpness.map(String.init) ?? "unknown"), exposure \(q.exposure)") }
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .combine)
    }
}
