import Foundation

/// An 8-bit greyscale image. Every hash and quality metric works on this, so they can be tested without a device.
public struct LumaImage: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, pixels.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Area-averaged downscale. Averaging keeps hashes stable across different source resolutions.
    public func resampled(width w: Int, height h: Int) -> [Float] {
        var out = [Float](repeating: 0, count: w * h)
        // Horizontal pass, then vertical, each weighting partially covered pixels.
        var mid = [Float](repeating: 0, count: w * height)
        let sx = Double(width) / Double(w)
        let sy = Double(height) / Double(h)
        pixels.withUnsafeBufferPointer { src in
            for x in 0..<w {
                let a = Double(x) * sx, b = a + sx
                let i0 = Int(a), i1 = min(width - 1, Int(b.rounded(.up)) - 1)
                for i in i0...max(i0, i1) {
                    let cover = Float(min(b, Double(i + 1)) - max(a, Double(i)))
                    for y in 0..<height { mid[y * w + x] += Float(src[y * width + i]) * cover }
                }
            }
        }
        for y in 0..<h {
            let a = Double(y) * sy, b = a + sy
            let i0 = Int(a), i1 = min(height - 1, Int(b.rounded(.up)) - 1)
            for i in i0...max(i0, i1) {
                let cover = Float(min(b, Double(i + 1)) - max(a, Double(i)))
                for x in 0..<w { out[y * w + x] += mid[i * w + x] * cover }
            }
        }
        let norm = Float(1 / (sx * sy))
        for i in out.indices { out[i] *= norm }
        return out
    }

    public var meanAndDeviation: (mean: Double, deviation: Double) {
        var sum = 0, squares = 0
        for p in pixels { let v = Int(p); sum += v; squares += v * v }
        let n = Double(pixels.count)
        let mean = Double(sum) / n
        return (mean, max(0, Double(squares) / n - mean * mean).squareRoot())
    }
}
