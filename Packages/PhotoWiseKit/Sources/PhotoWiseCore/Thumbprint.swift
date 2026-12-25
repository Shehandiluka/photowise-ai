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

/// How two thumbprints relate once one has been laid over the other as well as it goes.
public struct ThumbMatch: Sendable, Equatable {
    /// Correlation over the parts that belong together: 1 is the same picture, whatever its brightness and contrast.
    public var correlation: Double
    /// The part of the picture where the two agree. Below 1 when something was added, or somebody moved.
    public var agreement: Double
    /// Largest difference in any small area, in units of the picture's own contrast.
    public var worstArea: Double
    /// Share of the larger picture's width that the smaller one shows. 1 means the same frame.
    public var scale: Double
    /// The areas that disagree are one strip along an edge, as a caption leaves behind.
    public var differsOnlyInStrip: Bool

    // Limits from half of the evaluation pictures, checked on the other half. Resized, compressed and forwarded copies stay
    // below 0.1 in every area, while two shots of one scene rarely come below 0.6.
    /// Nothing but resizing, compression or an even change of brightness.
    var isSamePicture: Bool { correlation >= 0.985 && worstArea <= 0.2 }
    /// One picture with a filter, or two shots in which hardly anything moved. Not to be told apart from here.
    var isNearlySame: Bool { correlation >= 0.96 && worstArea <= 0.7 }
    var isCaptioned: Bool { differsOnlyInStrip && correlation >= 0.985 }
    var isCrop: Bool { scale < 0.985 && scale >= 0.62 && correlation >= 0.94 && worstArea <= 0.7 }
}

extension Thumbprint {
    /// Lays `other` over this picture without cropping either.
    public func compare(_ other: Thumbprint) -> ThumbMatch? {
        let ra = Double(width) / Double(height), rb = Double(other.width) / Double(other.height)
        guard max(ra, rb) / min(ra, rb) < 1.06 else { return nil }
        return Self.judge(samples(x: 0, y: 0, w: 1, h: 1, columns: 48, rows: 48), other.samples(x: 0, y: 0, w: 1, h: 1, columns: 48, rows: 48), scale: 1)
    }

    /// Looks for one picture inside the other, down to `minimum` of its width.
    public func findCrop(_ other: Thumbprint, minimum: Double = 0.6) -> ThumbMatch? {
        let one = Self.search(other, inside: self, minimum), two = Self.search(self, inside: other, minimum)
        return [one, two].compactMap { $0 }.max { $0.correlation < $1.correlation }
    }

    private static func search(_ small: Thumbprint, inside big: Thumbprint, _ minimum: Double) -> ThumbMatch? {
        let n = 16
        let target = small.samples(x: 0, y: 0, w: 1, h: 1, columns: n, rows: n)
        // The small picture keeps its shape inside the big one.
        let shape = (Double(small.width) / Double(small.height)) / (Double(big.width) / Double(big.height))
        var best = (score: -1.0, x: 0.0, y: 0.0, w: 1.0)
        func attempt(_ x: Double, _ y: Double, _ w: Double) {
            let h = w / shape
            guard w <= 1.0001, h <= 1.0001, x >= -0.0001, y >= -0.0001, x + w <= 1.0001, y + h <= 1.0001 else { return }
            let c = correlation(big.samples(x: x, y: y, w: w, h: h, columns: n, rows: n), target)
            if c > best.score { best = (c, x, y, w) }
        }
        var w = min(1, shape)
        while w >= minimum {
            let h = w / shape
            if h <= 1.0001 {
                let across = Int(((1 - w) / 0.04).rounded(.up)), down = Int((max(0, 1 - h) / 0.04).rounded(.up))
                for i in 0...max(0, across) { for j in 0...max(0, down) {
                    attempt(across == 0 ? 0 : (1 - w) * Double(i) / Double(across), down == 0 ? 0 : max(0, 1 - h) * Double(j) / Double(down), w)
                } }
            }
            w -= 0.03
        }
        guard best.score > 0.75 else { return nil }
        var step = 0.02
        while step > 0.002 {
            let was = best
            for dw in [-step, 0, step] { for dx in [-step, 0, step] { for dy in [-step, 0, step] { attempt(was.x + dx - dw / 2, was.y + dy - dw / 2, was.w + dw) } } }
            if best.score <= was.score { step /= 2 }
        }
        let fine = 48
        return judge(big.samples(x: best.x, y: best.y, w: best.w, h: best.w / shape, columns: fine, rows: fine), small.samples(x: 0, y: 0, w: 1, h: 1, columns: fine, rows: fine), scale: best.w)
    }

    /// Bilinear samples of a part of the picture. Coordinates run from 0 to 1.
    private func samples(x: Double, y: Double, w: Double, h: Double, columns: Int, rows: Int) -> [Float] {
        var out = [Float](repeating: 0, count: columns * rows)
        var across: [(Int, Int, Float)] = []
        across.reserveCapacity(columns)
        for c in 0..<columns {
            let p = min(Double(width) - 1, max(0, (x + w * (Double(c) + 0.5) / Double(columns)) * Double(width) - 0.5)), i = Int(p)
            across.append((i, min(width - 1, i + 1), Float(p - Double(i))))
        }
        pixels.withUnsafeBufferPointer { px in
            for r in 0..<rows {
                let p = min(Double(height) - 1, max(0, (y + h * (Double(r) + 0.5) / Double(rows)) * Double(height) - 0.5)), j = Int(p)
                let top = j * width, bottom = min(height - 1, j + 1) * width, v = Float(p - Double(j))
                for c in 0..<columns {
                    let (a, b, u) = across[c]
                    let one = Float(px[top + a]) * (1 - u) + Float(px[top + b]) * u
                    let two = Float(px[bottom + a]) * (1 - u) + Float(px[bottom + b]) * u
                    out[r * columns + c] = one * (1 - v) + two * v
                }
            }
        }
        return out
    }

    private static func correlation(_ a: [Float], _ b: [Float]) -> Double {
        let n = Float(a.count)
        var sa: Float = 0, sb: Float = 0, aa: Float = 0, bb: Float = 0, ab: Float = 0
        for i in a.indices { let x = a[i], y = b[i]; sa += x; sb += y; aa += x * x; bb += y * y; ab += x * y }
        let va = aa - sa * sa / n, vb = bb - sb * sb / n
        guard va > n, vb > n else { return 0 }
        return Double((ab - sa * sb / n) / (va * vb).squareRoot())
    }

    /// Fits brightness and contrast, then sees which of 8 × 8 areas still differ. Areas that differ are left out of a second fit.
    private static func judge(_ a: [Float], _ b: [Float], scale: Double) -> ThumbMatch? {
        let side = 48, cells = 8, cell = side / cells
        var use = [Bool](repeating: true, count: cells * cells), error = [Double](repeating: 0, count: cells * cells)
        var correlation = 0.0
        for round in 0..<3 {
            var n: Float = 0, sa: Float = 0, sb: Float = 0, aa: Float = 0, bb: Float = 0, ab: Float = 0
            for y in 0..<side { for x in 0..<side where use[y / cell * cells + x / cell] {
                let p = a[y * side + x], q = b[y * side + x]
                n += 1; sa += p; sb += q; aa += p * p; bb += q * q; ab += p * q
            } }
            let va = aa - sa * sa / n, vb = bb - sb * sb / n, cov = ab - sa * sb / n
            guard n > 0, va > n * 4, vb > n * 4 else { return nil }
            correlation = Double(cov / (va * vb).squareRoot())
            if round == 2 { break }
            let gain = cov / va, offset = (sb - gain * sa) / n, spread = Double((vb / n).squareRoot())
            for c in 0..<(cells * cells) {
                var sum: Float = 0
                for y in 0..<cell { for x in 0..<cell {
                    let i = (c / cells * cell + y) * side + c % cells * cell + x, d = b[i] - gain * a[i] - offset
                    sum += d * d
                } }
                error[c] = Double((sum / Float(cell * cell)).squareRoot()) / max(spread, 12)
            }
            let median = error.sorted()[error.count / 2], limit = max(0.45, median * 4)
            for c in use.indices { use[c] = error[c] <= limit }
            if use.filter({ $0 }).count < use.count / 3 { return ThumbMatch(correlation: correlation, agreement: 0, worstArea: error.max() ?? 9, scale: scale, differsOnlyInStrip: false) }
        }
        let bad = use.indices.filter { !use[$0] }
        let agreement = Double(use.count - bad.count) / Double(use.count)
        return ThumbMatch(correlation: correlation, agreement: agreement, worstArea: error.max() ?? 0, scale: scale, differsOnlyInStrip: isStrip(bad, cells))
    }

    /// Whole rows at the top or bottom, at most three, holding nearly all of the areas that differ.
    private static func isStrip(_ bad: [Int], _ cells: Int) -> Bool {
        guard bad.count >= cells / 2 else { return false }
        for rows in 1...3 {
            for band in [Set(0..<rows), Set((cells - rows)..<cells)] where bad.allSatisfy({ band.contains($0 / cells) }) { return true }
        }
        return false
    }
}
