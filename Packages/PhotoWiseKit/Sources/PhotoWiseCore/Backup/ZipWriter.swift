import Foundation

public struct CRC32: Sendable {
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    private var state: UInt32 = 0xFFFF_FFFF
    public init() {}
    public var value: UInt32 { state ^ 0xFFFF_FFFF }
    public mutating func update(_ data: Data) {
        var s = state
        Self.table.withUnsafeBufferPointer { t in
            data.withUnsafeBytes { for b in $0 { s = t[Int((s ^ UInt32(b)) & 255)] ^ (s >> 8) } }
        }
        state = s
    }
}

/// Writes a ZIP archive as a stream, without knowing file sizes beforehand. Files are stored, not compressed,
/// because photos and videos already are. Kept below the 4 GB where the classic format ends.
public struct ZipWriter: Sendable {
    public enum Failure: Error { case tooLarge }
    static let limit: UInt64 = 0xFFFF_FFFF

    private struct Entry: Sendable { var name: Data, date: Date, crc: UInt32, size: UInt64, offset: UInt64 }
    private var entries: [Entry] = []
    private var offset: UInt64 = 0
    private var open: Entry?
    private var crc = CRC32()

    public init() {}
    public var count: Int { entries.count }

    public mutating func begin(name: String, date: Date) throws -> Data {
        precondition(open == nil)
        guard offset < Self.limit, entries.count < 65_000 else { throw Failure.tooLarge }
        let e = Entry(name: Data(name.utf8), date: date, crc: 0, size: 0, offset: offset)
        open = e
        crc = CRC32()
        var d = Data()
        d.le32(0x0403_4B50); d.le16(20)
        d.le16(0x0808) // sizes follow the data, names are UTF-8
        d.le16(0)
        d.dosTime(date)
        d.le32(0); d.le32(0); d.le32(0)
        d.le16(UInt16(e.name.count)); d.le16(9)
        d.append(e.name)
        d.timestamp(date)
        offset += UInt64(d.count)
        return d
    }

    /// Call with every piece of the file, in order. The piece itself is what goes on the wire.
    public mutating func add(_ piece: Data) throws {
        crc.update(piece)
        open!.size += UInt64(piece.count)
        offset += UInt64(piece.count)
        guard offset < Self.limit else { throw Failure.tooLarge }
    }

    public mutating func end() -> Data {
        var e = open!
        open = nil
        e.crc = crc.value
        entries.append(e)
        var d = Data()
        d.le32(0x0807_4B50); d.le32(e.crc); d.le32(UInt32(e.size)); d.le32(UInt32(e.size))
        offset += UInt64(d.count)
        return d
    }

    public func finish() throws -> Data {
        var d = Data()
        for e in entries {
            d.le32(0x0201_4B50); d.le16(0x0314); d.le16(20); d.le16(0x0808); d.le16(0)
            d.dosTime(e.date)
            d.le32(e.crc); d.le32(UInt32(e.size)); d.le32(UInt32(e.size))
            d.le16(UInt16(e.name.count)); d.le16(9); d.le16(0); d.le16(0); d.le16(0)
            d.le32(0o100644 << 16); d.le32(UInt32(e.offset))
            d.append(e.name)
            d.timestamp(e.date)
        }
        guard offset + UInt64(d.count) < Self.limit else { throw Failure.tooLarge }
        let size = UInt32(d.count)
        d.le32(0x0605_4B50); d.le16(0); d.le16(0); d.le16(UInt16(entries.count)); d.le16(UInt16(entries.count))
        d.le32(size); d.le32(UInt32(offset)); d.le16(0)
        return d
    }
}

private extension Data {
    mutating func le16(_ v: UInt16) { append(UInt8(v & 255)); append(UInt8(v >> 8)) }
    mutating func le32(_ v: UInt32) { le16(UInt16(v & 0xFFFF)); le16(UInt16(v >> 16)) }

    /// ZIP's own time field: local time, in steps of two seconds, from 1980.
    mutating func dosTime(_ date: Date) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let y = Swift.min(2107, Swift.max(1980, c.year ?? 1980))
        let hour: Int = c.hour ?? 0, minute: Int = c.minute ?? 0, second: Int = c.second ?? 0
        let month: Int = c.month ?? 1, day: Int = c.day ?? 1
        let time: Int = hour * 2048 + minute * 32 + second / 2
        let days: Int = (y - 1980) * 512 + month * 32 + day
        le16(UInt16(time))
        le16(UInt16(days))
    }

    /// The exact time as well, which tools prefer when they know it.
    mutating func timestamp(_ date: Date) {
        le16(0x5455); le16(5); append(1)
        le32(UInt32(truncatingIfNeeded: Int64(Swift.max(0, Swift.min(date.timeIntervalSince1970, 4_000_000_000)))))
    }
}
