import SwiftUI

struct PrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                section("Your photos never leave", "Every check runs on this iPhone with Apple’s own frameworks. PhotoWise has no server, no account, no ads and no analytics.")
                section("What PhotoWise saves", "An index with each item’s Photos identifier, dates, dimensions, size, visual fingerprints, quality scores and category. It never saves pictures, places, file names or recognized text.")
                section("Where it’s saved", "Only in this app, protected by iOS until you first unlock the phone, and left out of backups. Erase it any time in Settings.")
                section("When the network is used", "PhotoWise has no server to talk to. When a preview or original is only in your iCloud, Apple’s Photos can fetch it for PhotoWise. That happens for what you see on screen, and for a scan on Wi-Fi. You choose this in Settings. Google links open in Google’s app or your browser.")
                section("If you change your mind", "Turn off photo access in iOS Settings and PhotoWise stops at once. Deleting the app deletes its index.")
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
