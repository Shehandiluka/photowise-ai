import UIKit

/// PhotoWise only opens Google Photos. It has no Google sign-in and calls no Google API: since 31 March 2025 the
/// Library API covers app-created items only, so no app can check or clean someone's whole cloud library.
@MainActor
enum GooglePhotosLinks {
    static let web = URL(string: "https://photos.google.com")!
    static let manageStorage = URL(string: "https://photos.google.com/quotamanagement")!
    static let backupHelp = URL(string: "https://support.google.com/photos/answer/6193313")!
    static let freeUpSpaceHelp = URL(string: "https://support.google.com/photos/answer/6128843")!
    private static let app = URL(string: "googlephotos://")!

    static var isAppInstalled: Bool { UIApplication.shared.canOpenURL(app) }
    static func open() { UIApplication.shared.open(isAppInstalled ? app : web) }
}
