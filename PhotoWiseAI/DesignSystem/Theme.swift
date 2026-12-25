import SwiftUI
import UIKit

/// PhotoWise borrows from the photographer's contact sheet: rows of small frames, a green pencil ring around the
/// keepers and a red cross through the rejects. Everything else stays quiet so the photos carry the colour.
enum Theme {
    static let background = dynamic(0xEEF1F0, 0x0C1211)
    static let surface = dynamic(0xFFFFFF, 0x161E1D)
    static let sunken = dynamic(0xE1E7E5, 0x222C2A)
    static let ink = dynamic(0x11201D, 0xEAF1EF)
    static let secondaryInk = dynamic(0x52635F, 0x9DB0AB)
    static let keep = dynamic(0x0B6E58, 0x4CD0AD)
    static let reject = dynamic(0xC72E22, 0xFF7466)
    /// Red behind a white symbol, on top of a photo.
    static let rejectFill = Color(red: 0.82, green: 0.18, blue: 0.13)
    static let caution = dynamic(0x8F5E00, 0xF2BD4B)
    static let video = dynamic(0x3D5BA9, 0x93AEF5)
    /// Text and icons on top of `keep` or `reject`.
    static let onAccent = dynamic(0xFFFFFF, 0x0A1412)

    static let hairline = dynamic(0xD3DBD8, 0x2B3634)
    static let corner = Radius.card
    static let frameCorner = Radius.photo

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// The only distances used between things.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

enum Radius {
    static let photo: CGFloat = 6
    static let control: CGFloat = 12
    static let card: CGFloat = 20
}

/// Two speeds. Anything that repeats or lasts is avoided, for calm and for the battery.
enum Motion {
    static let quick = Animation.snappy(duration: 0.2)
    static let standard = Animation.snappy(duration: 0.32)
}

extension Font {
    /// Wide figures for the few numbers that matter. Scales with Dynamic Type like any text style.
    static let figure = Font.system(.largeTitle, weight: .semibold).width(.expanded).monospacedDigit()
    static let smallFigure = Font.system(.title3, weight: .semibold).width(.expanded).monospacedDigit()
}

struct Card<Content: View>: View {
    var spacing: CGFloat = Space.m
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: .rect(cornerRadius: Radius.card))
    }
}

/// A symbol on a soft tile, the same size everywhere.
struct IconTile: View {
    let symbol: String
    var color = Theme.keep
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 36
    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold)).foregroundStyle(color)
            .frame(width: side, height: side)
            .background(color.opacity(0.13), in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.title3.bold()).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Grey shapes in place of numbers that are still being read. Still, not shimmering.
struct Skeleton: View {
    var body: some View {
        VStack(spacing: Space.l) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: Radius.card).fill(Theme.sunken).frame(height: i == 0 ? 190 : 120)
            }
        }
        .accessibilityElement().accessibilityLabel("Loading")
    }
}

/// One horizontal bar split by share. Parts must not overlap.
struct SplitBar: View {
    struct Part: Identifiable { let id: String; let value: Double; let color: Color }
    let parts: [Part]
    var height: CGFloat = 12
    var body: some View {
        let total = max(parts.reduce(0) { $0 + $1.value }, 1)
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(parts.filter { $0.value > 0 }) { p in
                    Rectangle().fill(p.color).frame(width: max(3, (g.size.width - CGFloat(parts.count - 1) * 2) * p.value / total))
                }
            }
        }
        .frame(height: height).clipShape(.capsule).accessibilityHidden(true)
    }
}

/// A square photo grid's columns.
func photoColumns(_ count: Int) -> [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 2), count: count) }

struct PrimaryButtonStyle: ButtonStyle {
    var color = Theme.keep
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(color.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35), in: .rect(cornerRadius: Radius.control))
    }
}

struct QuietButtonStyle: ButtonStyle {
    var color = Theme.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Theme.sunken.opacity(configuration.isPressed ? 0.6 : 1), in: .rect(cornerRadius: Radius.control))
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle { Button(action: action) { Text(actionTitle).foregroundStyle(Theme.onAccent) }.buttonStyle(.borderedProminent).tint(Theme.keep) }
        }
    }
}

struct Notice: View {
    let symbol: String
    let text: String
    var color = Theme.caution
    var body: some View {
        Label {
            Text(text).foregroundStyle(Theme.ink)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.footnote)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// - Parameter isWide: for grids. Text and cards keep a comfortable width on an iPad.
    func screenBackground(isWide: Bool = false) -> some View {
        frame(maxWidth: isWide ? .infinity : 820).frame(maxWidth: .infinity).background(Theme.background.ignoresSafeArea())
    }
}
