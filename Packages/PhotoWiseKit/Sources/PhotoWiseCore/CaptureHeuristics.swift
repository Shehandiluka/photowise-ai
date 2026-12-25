import Foundation

/// Reads hints from an original file name, then forgets it. File names are never stored.
public enum CaptureHeuristics {
    /// ReplayKit names screen recordings this way. Photos has no public flag for them on iOS 17.
    public static func isScreenRecording(fileName: String) -> Bool { fileName.hasPrefix("RPReplay") }

    private static let cameraPrefixes = ["IMG_", "IMG-E", "DSC", "DCIM", "PXL_", "MVIMG", "GOPR", "GH0", "GX0", "DJI", "_MG_", "CIMG", "SAM_", "P10", "MVI_", "MOV_", "VID_"]

    /// 20220408_101530.jpg from a Samsung, IMG20220408101530.jpg from an Oppo or OnePlus.
    static func startsWithTime(_ name: String) -> Bool {
        var s = Substring(name)
        for p in ["IMG", "VID", "PANO"] where s.hasPrefix(p) { s = s.dropFirst(p.count) }
        let digits = s.filter(\.isNumber).prefix(14)
        guard digits.count == 14, s.prefix(8).allSatisfy(\.isNumber), let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)) else { return false }
        return (1990...2100).contains(year) && (1...12).contains(month)
    }

    /// - Returns: true when the file was probably saved from a chat, browser or another app.
    public static func looksSavedFromElsewhere(fileName: String, hasLocation: Bool, width: Int, height: Int, kind: MediaKind) -> Bool {
        if hasLocation { return false }
        let name = fileName.uppercased()
        // WhatsApp on Android: IMG-20240101-WA0001.jpg
        if name.contains("-WA") { return true }
        guard cameraPrefixes.contains(where: name.hasPrefix) || startsWithTime(name) else { return true }
        // Apps that save through UIKit also produce IMG_1234, but at sizes no iPhone camera shoots.
        return kind == .image && !name.hasSuffix(".HEIC") && !name.hasSuffix(".DNG") && max(width, height) <= 2048
    }
}
