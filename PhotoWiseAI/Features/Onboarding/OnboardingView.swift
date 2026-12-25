import PhotoWiseCore
import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch step {
                    case 0: intro
                    case 1: control
                    default: permission
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(step)
                .transition(reduceMotion ? .opacity : .push(from: .trailing))
            }
            .scrollBounceBehavior(.basedOnSize)
            footer.padding(24)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .animation(.snappy, value: step)
    }

    private var intro: some View {
        Group {
            SampleSheet(marks: [.none, .keep, .none, .none, .none, .reject, .reject, .none, .keep])
            Text("Keep the photos that matter").font(.largeTitle.bold())
            Text("PhotoWise reads your library like a contact sheet. It finds copies, near-identical shots, blurry frames and heavy videos, then lets you decide.")
                .foregroundStyle(Theme.secondaryInk)
        }
    }

    private var control: some View {
        Group {
            Text("You make every call").font(.largeTitle.bold())
            point("hand.tap", tr("Nothing is deleted for you"), tr("You mark photos, review the list, and confirm. iOS then asks you once more."))
            point("heart", tr("Favorites are protected"), tr("Favorites, hidden photos and recent shots are never marked unless you mark them yourself."))
            point("lock.iphone", tr("Photos stay on this iPhone"), tr("All analysis runs on the device. PhotoWise has no account and no analytics."))
        }
    }

    private var permission: some View {
        Group {
            Text("Let PhotoWise see your library").font(.largeTitle.bold())
            Text("iOS will ask which photos PhotoWise may use.").foregroundStyle(Theme.secondaryInk)
            point("photo.stack", tr("Full Access"), tr("Needed to find copies across your whole library."))
            point("photo.badge.checkmark", tr("Limited Access"), tr("PhotoWise checks only the photos you pick, and always says so."))
        }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Theme.keep).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(Theme.secondaryInk)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            if step < 2 {
                Button("Continue") { step += 1 }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button("Choose photo access") {
                    Task {
                        await model.requestAccess()
                        settings.hasOnboarded = true
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

/// A drawn contact sheet for the welcome screen. Shapes only, never presented as the user's photos.
private struct SampleSheet: View {
    let marks: [PencilMark]
    private let tones: [Color] = [0.82, 0.60, 0.72, 0.50, 0.88, 0.66, 0.67, 0.56, 0.76].map { Color(hue: 0.46, saturation: 0.16, brightness: $0) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(marks.indices, id: \.self) { i in
                Rectangle().fill(tones[i].gradient)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        Ellipse().fill(.black.opacity(0.16)).frame(height: 34).offset(x: CGFloat(i % 3 - 1) * 20, y: 14)
                    }
                    .clipped()
                    .overlay {
                        PencilShape(mark: marks[i])
                            .stroke(marks[i] == .keep ? Theme.keep : Theme.reject, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .padding(10)
                    }
                    .clipShape(.rect(cornerRadius: Theme.frameCorner))
            }
        }
        .accessibilityHidden(true)
    }
}
