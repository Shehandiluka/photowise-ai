import Foundation

/// Reads hints from an original file name, then forgets it. File names are never stored.
public enum CaptureHeuristics {
    /// ReplayKit names screen recordings this way. Photos has no public flag for them on iOS 17.
    public static func isScreenRecording(fileName: String) -> Bool { fileName.hasPrefix("RPReplay") }

    private static let cameraPrefixes = ["IMG_", "IMG-E", "DSC", "DCIM", "PXL_", "MVIMG", "GOPR", "GH0", "GX0", "DJI", "_MG_", "CIMG", "SAM_", "P10", "MVI_", "MOV_", "VID_"]

    /// - Returns: true when the file was probably saved from a chat, browser or another app.
    public static func looksSavedFromElsewhere(fileName: String, hasLocation: Bool, width: Int, height: Int, kind: MediaKind) -> Bool {
        if hasLocation { return false }
        let name = fileName.uppercased()
        // WhatsApp on Android: IMG-20240101-WA0001.jpg
        if name.contains("-WA") { return true }
        guard cameraPrefixes.contains(where: name.hasPrefix) else { return true }
        // Apps that save through UIKit also produce IMG_1234, but at sizes no iPhone camera shoots.
        return kind == .image && !name.hasSuffix(".HEIC") && !name.hasSuffix(".DNG") && max(width, height) <= 2048
    }
}
