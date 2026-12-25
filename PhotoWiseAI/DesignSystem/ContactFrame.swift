import PhotoWiseCore
import SwiftUI

enum PencilMark { case none, keep, reject }

/// A hand-drawn ring or cross. Slightly uneven on purpose, the way a grease pencil looks on a print.
struct PencilShape: Shape {
    let mark: PencilMark
    func path(in r: CGRect) -> Path {
        var p = Path()
        switch mark {
        case .none: break
        case .keep:
            let c = CGPoint(x: r.midX, y: r.midY)
            for i in 0...44 {
                let t: Double = Double(i) / 40 * 2 * Double.pi - 2.2
                let drift: Double = Double(i) / 44 * 0.06
                let wobble = CGFloat(1 + 0.035 * sin(t * 3) - drift)
                let dx: CGFloat = r.width / 2 * wobble * CGFloat(cos(t))
                let dy: CGFloat = r.height / 2 * wobble * CGFloat(sin(t))
                let pt = CGPoint(x: c.x + dx, y: c.y + dy)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        case .reject:
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
            p.move(to: at(0.06, 0.10))
            p.addQuadCurve(to: at(0.95, 0.96), control: at(0.58, 0.44))
            p.move(to: at(0.92, 0.05))
            p.addQuadCurve(to: at(0.04, 0.92), control: at(0.45, 0.45))
        }
        return p
    }
}

/// Shows an asset's picture at the resolution its place on screen needs, and says so when it cannot.
struct AssetPicture: View {
    let asset: PhotoAssetRecord
    var level = ImageLevel.grid
    var fills = true
    /// Review and full screen explain a missing original. Grid cells only show a small cloud.
    var explains = false

    @Environment(\.displayScale) private var scale
    @State private var shown: (id: String, version: Double, image: UIImage)?
    @State private var isFinal = false
    @State private var problem: ImageProblem?
    @State private var progress: Double?
    /// Raised by the user's own tap, which also allows this one download.
    @State private var attempt = 0

    var body: some View {
        GeometryReader { g in
            let request = ImageRequest(asset: asset, level: level, viewWidth: g.size.width, viewHeight: g.size.height, scale: scale, fills: fills)
            ZStack {
                Rectangle().fill(fills ? Theme.sunken : .clear)
                if let shown, shown.id == asset.id, shown.version == request.version {
                    Image(uiImage: shown.image).resizable().interpolation(.high)
                        .aspectRatio(contentMode: fills ? .fill : .fit)
                        .frame(width: g.size.width, height: g.size.height)
                } else if problem == nil, !fills { ProgressView() }
                if !isFinal { state }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .task(id: Load(request: request, attempt: attempt)) { await load(request) }
        }
        .contentShape(.rect)
    }

    private struct Load: Hashable { let request: ImageRequest, attempt: Int }

    private func load(_ request: ImageRequest) async {
        guard request.target.width > 1 else { return }
        if shown?.id != request.assetID || shown?.version != request.version { shown = nil }
        isFinal = false
        problem = nil
        progress = nil
        let allowNetwork = attempt > 0 || NetworkPolicy.shared.allowsOnScreen
        for await event in AssetImages.shared.pipeline.events(for: request, allowNetwork: allowNetwork) {
            guard !Task.isCancelled else { return }
            switch event {
            case .preview(let i): shown = (request.assetID, request.version, i)
            case .progress(let p): progress = p < 1 ? p : nil
            case .final(let i): shown = (request.assetID, request.version, i); isFinal = true; progress = nil
            case .problem(let p): problem = p; progress = nil
            }
        }
    }

    @ViewBuilder
    private var state: some View {
        if explains {
            VStack(spacing: Space.s) {
                if let progress {
                    ProgressView(value: progress).frame(width: 120).tint(.white)
                    Text("Loading from iCloud, \(progress.formatted(.percent.precision(.fractionLength(0))))")
                } else if let problem {
                    Text(text(problem)).multilineTextAlignment(.center)
                    if problem != .missing {
                        Button(problem == .needsDownload ? "Load from iCloud" : "Try again") { attempt += 1 }
                            .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent).tint(Theme.keep)
                    }
                } else if shown != nil { Text("Preview, sharpening") }
            }
            .font(.footnote).foregroundStyle(.white)
            .padding(problem == nil && progress == nil && shown == nil ? 0 : Space.m)
            .background(.black.opacity(problem == nil && progress == nil && shown == nil ? 0 : 0.6), in: .rect(cornerRadius: Radius.control))
            .padding(Space.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: problem == nil ? .top : .center)
        } else if progress != nil || problem != nil {
            Image(systemName: progress != nil ? "icloud.and.arrow.down" : problem == .needsDownload || problem == .offline ? "icloud" : "exclamationmark.triangle")
                .font(.caption2.weight(.bold)).foregroundStyle(.white).padding(5)
                .background(.black.opacity(0.5), in: .circle).padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }

    private func text(_ p: ImageProblem) -> String {
        let small = shown == nil ? "" : tr("This is only a small preview. ")
        switch p {
        case .needsDownload: return small + tr("The sharp version is in iCloud.")
        case .offline: return small + tr("You’re offline, and the sharp version is in iCloud.")
        case .missing: return tr("This item is no longer in your library.")
        case .failed: return small + tr("Photos couldn’t load the sharp version.")
        }
    }
}

/// One frame of the contact sheet: the picture, its pencil mark and the badges that affect a decision.
struct ContactFrame: View {
    let asset: PhotoAssetRecord
    var mark: PencilMark = .none
    var level = ImageLevel.grid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AssetPicture(asset: asset, level: level)
            .overlay { if mark == .reject { Color.black.opacity(0.35) } }
            .overlay { PencilOverlay(mark: mark) }
            .overlay(alignment: .bottomLeading) { AssetBadges(asset: asset).padding(6) }
            .clipShape(.rect(cornerRadius: Radius.photo))
    }
}

struct PencilOverlay: View {
    let mark: PencilMark
    var width: CGFloat = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if mark != .none {
            PencilShape(mark: mark)
                .stroke(mark == .keep ? Color(red: 0.30, green: 0.85, blue: 0.68) : Color(red: 1, green: 0.33, blue: 0.27), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                .padding(mark == .keep ? 9 : 16)
                .shadow(color: .black.opacity(0.35), radius: 1.5)
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .scale(scale: 1.25).combined(with: .opacity))
        }
    }
}

struct AssetBadges: View {
    let asset: PhotoAssetRecord
    var body: some View {
        HStack(spacing: 4) {
            if asset.isFavorite { Image(systemName: "heart.fill") }
            if asset.kind == .video { Image(systemName: "play.fill"); Text(asset.durationText).monospacedDigit() }
        }
        .font(.caption2.weight(.semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 2)
    }
}
