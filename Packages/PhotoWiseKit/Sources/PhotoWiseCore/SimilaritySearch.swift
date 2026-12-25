import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Compares every photo with every other by its Vision fingerprint. 30,000 photos make 450 million pairs, so this
/// works on blocks of a matrix and leaves the arithmetic to Accelerate.
public enum SimilaritySearch {
    public struct Pair: Sendable, Equatable {
        public var a: Int32, b: Int32
        public var distance: Float
    }

    static let block = 1024
    /// Protects memory in a library with thousands of nearly equal pictures.
    static let maxPairs = 3_000_000

    /// Pairs at most `limit` apart, each once, with `a` before `b`. Vectors that are nil or of another length are left out.
    public static func pairs(_ vectors: [FeatureVector?], within limit: Float, isCancelled: () -> Bool = { false }) -> [Pair] {
        let length = Dictionary(grouping: vectors.compactMap { $0?.values.count }, by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? 0
        let index = vectors.indices.filter { vectors[$0]?.values.count == length }
        guard length > 0, index.count > 1 else { return [] }
        let minimum = 1 - limit * limit / 2
        var out: [Pair] = []

        func load(_ start: Int) -> (rows: [Float], count: Int) {
            let part = index[start..<min(start + block, index.count)]
            var m = [Float](repeating: 0, count: part.count * length)
            for (r, i) in part.enumerated() {
                let v = vectors[i]!
                for (c, x) in v.values.enumerated() { m[r * length + c] = Float(x) * v.scale }
            }
            return (m, part.count)
        }

        for s in stride(from: 0, to: index.count, by: block) {
            let (left, n) = load(s)
            for t in stride(from: s, to: index.count, by: block) {
                if isCancelled() || out.count > maxPairs { return out }
                let (right, m) = t == s ? (left, n) : load(t)
                let dots = product(left, n, right, m, length)
                dots.withUnsafeBufferPointer { d in
                    for i in 0..<n {
                        let row = i * m
                        for j in (s == t ? i + 1 : 0)..<max(m, s == t ? i + 1 : 0) where d[row + j] >= minimum {
                            out.append(Pair(a: Int32(index[s + i]), b: Int32(index[t + j]), distance: max(0, 2 - 2 * d[row + j]).squareRoot()))
                        }
                    }
                }
            }
        }
        return out
    }

    /// Row i, column j: the dot product of row i on the left and row j on the right.
    private static func product(_ a: [Float], _ n: Int, _ b: [Float], _ m: Int, _ length: Int) -> [Float] {
        var out = [Float](repeating: 0, count: n * m)
        #if canImport(Accelerate)
        var turned = [Float](repeating: 0, count: m * length)
        vDSP_mtrans(b, 1, &turned, 1, vDSP_Length(length), vDSP_Length(m))
        vDSP_mmul(a, 1, turned, 1, &out, 1, vDSP_Length(n), vDSP_Length(m), vDSP_Length(length))
        #else
        a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
            for i in 0..<n { for j in 0..<m {
                var sum = SIMD8<Float>()
                var k = 0
                while k + 8 <= length {
                    let x = UnsafeRawPointer(a.baseAddress! + i * length + k).loadUnaligned(as: SIMD8<Float>.self)
                    let y = UnsafeRawPointer(b.baseAddress! + j * length + k).loadUnaligned(as: SIMD8<Float>.self)
                    sum += x * y
                    k += 8
                }
                var rest: Float = 0
                while k < length { rest += a[i * length + k] * b[j * length + k]; k += 1 }
                out[i * m + j] = sum.sum() + rest
            } }
        } }
        #endif
        return out
    }
}
