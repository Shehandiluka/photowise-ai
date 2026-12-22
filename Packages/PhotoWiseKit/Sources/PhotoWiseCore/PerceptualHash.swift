import Foundation

/// 64-bit perceptual hashes. `dct` is a classic pHash; `difference` is a dHash used as an independent second opinion.
public enum PerceptualHash {
    private static let size = 32

    /// cosTable[u * 32 + x] for the eight lowest frequencies.
    private static let cosTable: [Float] = {
        var t = [Float](repeating: 0, count: 8 * size)
        for u in 0..<8 {
            for x in 0..<size {
                t[u * size + x] = Float(cos(Double(2 * x + 1) * Double(u) * .pi / Double(2 * size)))
            }
        }
        return t
    }()

    public static func dct(_ image: LumaImage) -> UInt64 {
        let px = image.resampled(width: size, height: size)
        var rows = [Float](repeating: 0, count: 8 * size) // rows[u * 32 + y]
        for y in 0..<size {
            for u in 0..<8 {
                var s: Float = 0
                for x in 0..<size { s += px[y * size + x] * cosTable[u * size + x] }
                rows[u * size + y] = s
            }
        }
        var coefficients = [Float](repeating: 0, count: 64)
        for v in 0..<8 {
            for u in 0..<8 {
                var s: Float = 0
                for y in 0..<size { s += rows[u * size + y] * cosTable[v * size + y] }
                coefficients[v * 8 + u] = s
            }
        }
        // The DC term is plain brightness; leaving it out makes the hash exposure-tolerant.
        let median = coefficients.dropFirst().sorted()[31]
        var hash: UInt64 = 0
        for i in 1..<64 where coefficients[i] > median { hash |= 1 << UInt64(i) }
        return hash
    }

    public static func difference(_ image: LumaImage) -> UInt64 {
        let px = image.resampled(width: 9, height: 8)
        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 where px[y * 9 + x] > px[y * 9 + x + 1] { hash |= 1 << UInt64(y * 8 + x) }
        }
        return hash
    }

    @inline(__always)
    public static func distance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }

    /// Blank walls, black frames and empty pages all hash alike, so they must not be matched on hashes.
    public static func isInformative(_ image: LumaImage) -> Bool {
        image.resampled(width: size, height: size).deviation > 6
    }
}

private extension Array where Element == Float {
    var deviation: Float {
        let mean = reduce(0, +) / Float(count)
        return (reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(count)).squareRoot()
    }
}
