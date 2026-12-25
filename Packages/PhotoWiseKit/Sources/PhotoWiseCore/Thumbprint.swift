import Foundation

/// A tiny grey copy of a picture, 48 pixels on its long side. Hashes and Vision say that two pictures look alike.
/// Laying these over each other says whether they are the same picture.
public struct Thumbprint: Sendable, Hashable {
    public static let edge = 48
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init?(_ image: LumaImage) {
        let k = Double(Self.edge) / Double(max(image.width, image.height))
        width = max(8, Int((Double(image.width) * k).rounded()))
        height = max(8, Int((Double(image.height) * k).rounded()))
        guard image.width >= width, image.height >= height else { return nil }
        pixels = image.resampled(width: width, height: height).map { UInt8(max(0, min(255, $0.rounded()))) }
    }

    public init?(data: Data) {
        let b = [UInt8](data)
        guard b.count > 2, Int(b[0]) * Int(b[1]) == b.count - 2, b[0] >= 8, b[1] >= 8 else { return nil }
        width = Int(b[0]); height = Int(b[1]); pixels = Array(b[2...])
    }

    public var data: Data { Data([UInt8(width), UInt8(height)] + pixels) }
}
