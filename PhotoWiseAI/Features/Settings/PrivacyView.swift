import SwiftUI

struct PrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                section(tr("Your photos never leave"), tr("Every check runs on this iPhone with Apple’s own frameworks. PhotoWise has no account, no ads and no analytics. Photos go to a computer only when you copy them there yourself."))
                section(tr("What PhotoWise saves"), tr("An index with each item’s Photos identifier, dates, dimensions, size, visual fingerprints, quality scores and category, and a grey copy 48 pixels wide to tell copies from other shots. It never saves places, file names or recognized text."))
                section(tr("Where it’s saved"), tr("Only in this app, protected by iOS until you first unlock the phone, and left out of backups. Erase it any time in Settings."))
                section(tr("When the network is used"), tr("PhotoWise has no server to talk to. When a preview or original is only in your iCloud, Apple’s Photos can fetch it for PhotoWise. That happens for what you see on screen, and for a scan on Wi-Fi. You choose this in Settings. Google links open in Google’s app or your browser. Copy to a computer works only on your own network, while its screen is open and with the code shown there. Automatic backup sends large videos, encrypted, to the one computer you connected yourself."))
                section(tr("If you change your mind"), tr("Turn off photo access in iOS Settings and PhotoWise stops at once. Deleting the app deletes its index."))
            }
            .padding(16)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ text: String) -> some View {
        Card {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(Theme.secondaryInk)
        }
        .accessibilityElement(children: .combine)
    }
}
