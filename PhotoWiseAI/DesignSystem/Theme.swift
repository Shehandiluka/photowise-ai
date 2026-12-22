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
    static let caution = dynamic(0x8F5E00, 0xF2BD4B)
    static let video = dynamic(0x3D5BA9, 0x93AEF5)
    /// Text and icons on top of `keep` or `reject`.
    static let onAccent = dynamic(0xFFFFFF, 0x0A1412)

    static let corner: CGFloat = 16
    static let frameCorner: CGFloat = 4

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension Font {
    /// Wide figures for the few numbers that matter. Scales with Dynamic Type like any text style.
    static let figure = Font.system(.largeTitle, weight: .semibold).width(.expanded).monospacedDigit()
    static let smallFigure = Font.system(.title3, weight: .semibold).width(.expanded).monospacedDigit()
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.corner))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color = Theme.keep
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(color.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35), in: .rect(cornerRadius: 14))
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
            .background(Theme.sunken.opacity(configuration.isPressed ? 0.6 : 1), in: .rect(cornerRadius: 12))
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
    func screenBackground() -> some View { background(Theme.background.ignoresSafeArea()) }
}
