import Foundation

/// A unit-length embedding stored as 8-bit integers: about 0.8 KB per photo rather than 3 KB,
/// which matters when 30,000 of them are held in memory for grouping.
public struct FeatureVector: Sendable, Hashable {
    public let scale: Float
    public let values: [Int8]

    public init?(_ floats: [Float]) {
        let norm = floats.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        guard !floats.isEmpty, norm.isFinite, norm > 1e-6 else { return nil }
        let peak = floats.reduce(Float(0)) { max($0, abs($1)) } / norm
        scale = peak / 127
        let s = scale
        values = floats.map { Int8(max(-127, min(127, ($0 / norm / s).rounded()))) }
    }

    public init?(data: Data) {
        guard data.count > 4 else { return nil }
        let bytes = [UInt8](data)
        let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
        scale = Float(bitPattern: bits)
        guard scale.isFinite, scale > 0 else { return nil }
        values = bytes[4...].map { Int8(bitPattern: $0) }
    }

    public var data: Data {
        let b = scale.bitPattern
        var bytes: [UInt8] = [UInt8(b & 255), UInt8(b >> 8 & 255), UInt8(b >> 16 & 255), UInt8(b >> 24 & 255)]
        bytes.reserveCapacity(4 + values.count)
        for v in values { bytes.append(UInt8(bitPattern: v)) }
        return Data(bytes)
    }

    /// Euclidean distance between the unit vectors: 0 is identical, about 1.41 is unrelated.
    /// Vectors from different model revisions have different lengths and never match.
    public func distance(to other: FeatureVector) -> Float {
        guard values.count == other.values.count else { return .infinity }
        var dot: Int32 = 0
        values.withUnsafeBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                for i in 0..<a.count { dot &+= Int32(a[i]) &* Int32(b[i]) }
            }
        }
        return max(0, 2 - 2 * scale * other.scale * Float(dot)).squareRoot()
    }
}
