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
                let t = Double(i) / 40 * 2 * .pi - 2.2
                let wobble = 1 + 0.035 * sin(t * 3) - Double(i) / 44 * 0.06
                let pt = CGPoint(x: c.x + r.width / 2 * wobble * cos(t), y: c.y + r.height / 2 * wobble * sin(t))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        case .reject:
            p.move(to: CGPoint(x: r.minX + r.width * 0.06, y: r.minY + r.height * 0.10))
            p.addQuadCurve(to: CGPoint(x: r.maxX - r.width * 0.05, y: r.maxY - r.height * 0.04), control: CGPoint(x: r.midX + r.width * 0.08, y: r.midY - r.height * 0.06))
            p.move(to: CGPoint(x: r.maxX - r.width * 0.08, y: r.minY + r.height * 0.05))
            p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.04, y: r.maxY - r.height * 0.08), control: CGPoint(x: r.midX - r.width * 0.05, y: r.midY - r.height * 0.05))
        }
        return p
    }
}

/// Fills its frame with an asset's picture.
struct AssetThumbnail: View {
    let id: String
    var pixels: CGFloat = 360
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Rectangle()
            .fill(Theme.sunken)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed {
                    Image(systemName: "icloud.slash").foregroundStyle(Theme.secondaryInk)
                }
            }
            .clipped()
            .contentShape(.rect)
            .task(id: id) {
                for await update in AssetImages.shared.images(for: id, pixels: pixels, fill: true, allowNetwork: false) {
                    switch update {
                    case .image(let i, _): image = i
                    case .unavailable: failed = image == nil
                    case .downloading: break
                    }
                }
            }
    }
}

/// One frame of the contact sheet: the picture, its pencil mark and the badges that affect a decision.
struct ContactFrame: View {
    let asset: PhotoAssetRecord
    var mark: PencilMark = .none
    var pixels: CGFloat = 360
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AssetThumbnail(id: asset.id, pixels: pixels)
            .overlay { if mark == .reject { Color.black.opacity(0.35) } }
            .overlay {
                if mark != .none {
                    PencilShape(mark: mark)
                        .stroke(mark == .keep ? Color(red: 0.30, green: 0.85, blue: 0.68) : Color(red: 1, green: 0.33, blue: 0.27), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        .padding(mark == .keep ? 9 : 16)
                        .shadow(color: .black.opacity(0.35), radius: 1.5)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.25).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if asset.isFavorite { Image(systemName: "heart.fill") }
                    if asset.isCloudOnly == true { Image(systemName: "icloud") }
                    if asset.kind == .video { Text(asset.durationText).monospacedDigit() }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.7), radius: 2)
                .padding(6)
            }
            .clipShape(.rect(cornerRadius: Theme.frameCorner))
    }
}
