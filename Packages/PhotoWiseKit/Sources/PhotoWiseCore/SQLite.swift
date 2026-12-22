import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

public struct DatabaseError: Error, CustomStringConvertible, Sendable {
    public let message: String
    public let code: Int32
    /// The file itself is damaged, as opposed to locked, unreadable for now, or out of space.
    public var isCorruption: Bool { [11, 26].contains(code & 255) }
    public var isDiskFull: Bool { code & 255 == 13 }
    public var description: String { "Database error \(code): \(message)" }
}

enum SQLValue {
    case int(Int64), real(Double), text(String), blob(Data), null

    init(_ v: Int) { self = .int(Int64(v)) }
    init(_ v: Int?) { self = v.map { .int(Int64($0)) } ?? .null }
    init(_ v: Bool) { self = .int(v ? 1 : 0) }
    init(_ v: Bool?) { self = v.map { .int($0 ? 1 : 0) } ?? .null }
    init(_ v: Double?) { self = v.map { .real($0) } ?? .null }
    init(_ v: Date?) { self = v.map { .real($0.timeIntervalSince1970) } ?? .null }
    init(_ v: String?) { self = v.map { .text($0) } ?? .null }
    init(_ v: Data?) { self = v.map { .blob($0) } ?? .null }
    /// SQLite integers are signed, so hashes are stored by bit pattern.
    init(_ v: UInt64?) { self = v.map { .int(Int64(bitPattern: $0)) } ?? .null }
}

/// A thin wrapper over the system SQLite. Confined to the `PhotoIndex` actor, so it needs no locking of its own.
final class SQLiteConnection {
    private var handle: OpaquePointer?
    private var cache: [String: OpaquePointer] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let e = error()
            sqlite3_close_v2(handle)
            throw e
        }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit {
        cache.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(handle)
    }

    private func error() -> DatabaseError {
        DatabaseError(message: handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "could not open", code: handle.map { sqlite3_errcode($0) } ?? -1)
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let r = try body()
            try execute("COMMIT")
            return r
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let s = cache[sql] { return s }
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &s, nil) == SQLITE_OK, let s else { throw error() }
        cache[sql] = s
        return s
    }

    @discardableResult
    func run(_ sql: String, _ values: [SQLValue] = []) throws -> Int {
        try query(sql, values) { _ in }
        return Int(sqlite3_changes(handle))
    }

    @discardableResult
    func query<T>(_ sql: String, _ values: [SQLValue] = [], _ map: (Row) throws -> T) throws -> [T] {
        let s = try prepare(sql)
        defer { sqlite3_reset(s); sqlite3_clear_bindings(s) }
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            let rc: Int32
            switch v {
            case .int(let x): rc = sqlite3_bind_int64(s, n, x)
            case .real(let x): rc = sqlite3_bind_double(s, n, x)
            case .text(let x): rc = sqlite3_bind_text(s, n, x, -1, Self.transient)
            case .blob(let x): rc = x.withUnsafeBytes { sqlite3_bind_blob(s, n, $0.baseAddress, Int32(x.count), Self.transient) }
            case .null: rc = sqlite3_bind_null(s, n)
            }
            guard rc == SQLITE_OK else { throw error() }
        }
        var out: [T] = []
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: out.append(try map(Row(s)))
            case SQLITE_DONE: return out
            default: throw error()
            }
        }
    }

    struct Row {
        private let s: OpaquePointer
        init(_ s: OpaquePointer) { self.s = s }
        private func isNull(_ i: Int) -> Bool { sqlite3_column_type(s, Int32(i)) == SQLITE_NULL }
        func int(_ i: Int) -> Int { Int(sqlite3_column_int64(s, Int32(i))) }
        func optionalInt(_ i: Int) -> Int? { isNull(i) ? nil : int(i) }
        func bool(_ i: Int) -> Bool { int(i) != 0 }
        func double(_ i: Int) -> Double { sqlite3_column_double(s, Int32(i)) }
        func optionalDouble(_ i: Int) -> Double? { isNull(i) ? nil : double(i) }
        func date(_ i: Int) -> Date? { optionalDouble(i).map(Date.init(timeIntervalSince1970:)) }
        func string(_ i: Int) -> String? { sqlite3_column_text(s, Int32(i)).map { String(cString: $0) } }
        func hash(_ i: Int) -> UInt64? { isNull(i) ? nil : UInt64(bitPattern: sqlite3_column_int64(s, Int32(i))) }
        func data(_ i: Int) -> Data? {
            guard let p = sqlite3_column_blob(s, Int32(i)) else { return nil }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(s, Int32(i))))
        }
    }
}
