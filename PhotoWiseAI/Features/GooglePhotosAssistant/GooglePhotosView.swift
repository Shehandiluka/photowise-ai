import SwiftUI

struct GooglePhotosView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @State private var checks: Set<Int> = []

    private let items = [
        tr("Google Photos says “Backup complete” under your profile picture"),
        tr("I searched photos.google.com for a few old photos and found them"),
        tr("I searched for a few recent ones too, and a video"),
        tr("I’m signed in to the Google account I expect"),
        tr("Backup quality is set the way I want"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Notice(symbol: "info.circle", text: tr("PhotoWise can’t see your Google Photos library. Google doesn’t let other apps check or clean it, so these steps are yours to do."), color: Theme.video)
                Button(GooglePhotosLinks.isAppInstalled ? "Open Google Photos" : "Open photos.google.com") { GooglePhotosLinks.open() }.buttonStyle(PrimaryButtonStyle())
                checklist
                Card {
                    Text("Where a delete reaches").font(.headline)
                    reach(tr("PhotoWise or Apple Photos"), tr("Removes it from this iPhone, and from iCloud and your other Apple devices if iCloud Photos is on. A finished Google Photos backup normally stays."))
                    Divider()
                    reach(tr("The Google Photos app"), tr("With backup on, Delete removes it from Google’s cloud and from this iPhone. Delete from device removes only the iPhone copy."))
                    Divider()
                    reach(tr("photos.google.com in a browser"), tr("Removes the cloud copy. The iPhone copy stays, but may be backed up again."))
                }
                Card {
                    Text("Shrink your Google storage").font(.headline)
                    instruction(1, tr("Open Google’s storage manager with the button below."))
                    instruction(2, tr("Go through large videos, screenshots and blurry photos there."))
                    instruction(3, tr("Empty the Google Photos trash. Items in it still use your storage."))
                    instruction(4, tr("Copies you delete in PhotoWise may still exist in Google Photos. Remove those there too if you want the cloud space."))
                    Button("Open Google’s storage manager") { openURL(GooglePhotosLinks.manageStorage) }.buttonStyle(QuietButtonStyle(color: Theme.keep))
                }
                Card {
                    Text("Clear this iPhone, keep the cloud").font(.headline)
                    Text("Google Photos has its own “Free up space” button under your profile picture. It removes iPhone copies that Google itself has checked are backed up. PhotoWise can’t make that check.")
                        .font(.subheadline)
                    Text("With iCloud Photos on, it removes them from iCloud as well.").font(.subheadline.weight(.semibold))
                    Link("Google’s guide to freeing up space", destination: GooglePhotosLinks.freeUpSpaceHelp).font(.subheadline)
                    Link("Google’s guide to backup", destination: GooglePhotosLinks.backupHelp).font(.subheadline)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .tint(Theme.keep)
        .navigationTitle("Google Photos")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var checklist: some View {
        Card {
            Text("Before you delete").font(.headline)
            ForEach(items.indices, id: \.self) { i in
                Button { if checks.contains(i) { checks.remove(i) } else { checks.insert(i) } } label: {
                    Label { Text(items[i]).multilineTextAlignment(.leading).foregroundStyle(Theme.ink) } icon: {
                        Image(systemName: checks.contains(i) ? "checkmark.circle.fill" : "circle").foregroundStyle(checks.contains(i) ? Theme.keep : Theme.secondaryInk)
                    }
                    .font(.subheadline).frame(minHeight: 36)
                }
                .accessibilityAddTraits(checks.contains(i) ? .isSelected : [])
            }
            if let date = settings.backupConfirmedAt {
                Text("You confirmed your backup on \(date.formatted(date: .long, time: .shortened)). PhotoWise has not verified it, and newer photos may be missing.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                Button("Clear my confirmation") { settings.backupConfirmedAt = nil }.buttonStyle(QuietButtonStyle())
            } else {
                Button("I’ve checked my backup") { settings.backupConfirmedAt = Date() }.buttonStyle(QuietButtonStyle(color: Theme.keep)).disabled(checks.count < items.count)
            }
        }
    }

    private func reach(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(Theme.secondaryInk)
        }
        .accessibilityElement(children: .combine)
    }

    private func instruction(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.keep)
            Text(text).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }
}
