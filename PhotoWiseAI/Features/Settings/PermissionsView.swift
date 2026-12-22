import Photos
import PhotosUI
import PhotoWiseCore
import SwiftUI

struct PermissionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch model.access {
                case .full:
                    Card {
                        Label("Full access", systemImage: "checkmark.circle").font(.headline).foregroundStyle(Theme.keep)
                        Text("PhotoWise can look for copies across your whole library.").font(.subheadline)
                    }
                case .limited:
                    Card {
                        Label("Limited access", systemImage: "photo.badge.exclamationmark").font(.headline).foregroundStyle(Theme.caution)
                        Text("PhotoWise sees only the photos you picked. It can’t find copies among the rest, and a scan never counts as complete.").font(.subheadline)
                        Button("Pick more photos") { pickMore() }.buttonStyle(QuietButtonStyle(color: Theme.keep))
                    }
                default: AccessNeeded()
                }
                if model.access.canRead, model.stats.totalAssets > 0 {
                    Card {
                        Text("What PhotoWise can see").font(.headline)
                        LabeledContent("Photos", value: model.stats.images.formatted())
                        LabeledContent("Videos", value: model.stats.videos.formatted())
                        LabeledContent("Originals on this iPhone", value: model.stats.localOriginals.formatted())
                        LabeledContent("Originals in iCloud only", value: model.stats.cloudOriginals.formatted())
                        if model.stats.unknownLocation > 0 { LabeledContent("Location not known", value: model.stats.unknownLocation.formatted()) }
                        Text("An original in iCloud is not missing. Photos downloads it when you open it.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                    }
                }
                if model.access.canRead {
                    Button("Change access in iOS Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(QuietButtonStyle())
                }
                Card {
                    Text("Why PhotoWise asks").font(.headline)
                    Text("Reading lets it compare photos. Writing is needed only to delete what you confirm, and iOS asks you again each time.").font(.subheadline)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Photo access")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.refreshAccess() }
    }

    private func pickMore() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first, let root = scene.keyWindow?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: root) { _ in Task { @MainActor in model.startScan(retrySkipped: false) } }
    }
}
