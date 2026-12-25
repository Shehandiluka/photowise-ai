import Foundation
import PhotoWiseCore

extension Int64 {
    var fileSizeText: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: self)
    }
}

extension PhotoAssetRecord {
    /// "2.4 MB", or "about 2.4 MB" when the library did not report a size.
    var sizeText: String { isFileSizeExact ? fileSize.fileSizeText : tr("about \(fileSize.fileSizeText)") }
    var dimensionsText: String { "\(pixelWidth) × \(pixelHeight)" }
    var durationText: String {
        let s = Int(duration.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    var dateText: String { creationDate?.formatted(date: .abbreviated, time: .shortened) ?? tr("No date") }
    var resolutionName: String {
        switch min(pixelWidth, pixelHeight) {
        case 2160...: return "4K"
        case 1080..<2160: return "1080p"
        case 720..<1080: return "720p"
        default: return "\(min(pixelWidth, pixelHeight))p"
        }
    }

    var accessibilityText: String {
        var parts = [kind == .video ? tr("Video, \(durationText)") : isScreenshot ? tr("Screenshot") : tr("Photo"), dateText, sizeText]
        if isFavorite { parts.append("favorite") }
        return parts.joined(separator: ", ")
    }
}

/// "3 items". Sinhala puts the number after the noun and needs no plural here: "items 3ක්".
func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
    AppLanguage.current == "si" ? "\(trCore(many ?? one + "s")) \(n.formatted())ක්" : "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")"
}

extension Array where Element == PhotoAssetRecord {
    var allPhotos: Bool { allSatisfy { $0.kind == .image } }
}
