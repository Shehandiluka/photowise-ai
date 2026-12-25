import Foundation

/// The little of HTTP/1.1 that a browser on the same network needs.
public struct HTTPRequest: Sendable, Equatable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]
    public var body = Data()

    public var wantsClose: Bool { headers["connection"]?.lowercased() == "close" }
    public func cookie(_ name: String) -> String? {
        headers["cookie"]?.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
    }

    public enum Failure: Error { case malformed, tooLarge }
    static let maxHead = 16_384, maxBody = 4_194_304

    /// Takes one request off the front of the buffer, or returns nil if it is not all there yet.
    public static func take(from buffer: inout Data) throws -> HTTPRequest? {
        guard let split = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > maxHead { throw Failure.tooLarge }
            return nil
        }
        guard let head = String(data: buffer[buffer.startIndex..<split.lowerBound], encoding: .utf8) else { throw Failure.malformed }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), first[1].hasPrefix("/"), let url = URLComponents(string: String(first[1])) else { throw Failure.malformed }
        var headers: [String: String] = [:]
        for l in lines {
            guard let colon = l.firstIndex(of: ":") else { throw Failure.malformed }
            headers[l[..<colon].lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { throw Failure.malformed }
        let length = headers["content-length"].map { Int($0) ?? -1 } ?? 0
        guard length >= 0 else { throw Failure.malformed }
        guard length <= maxBody else { throw Failure.tooLarge }
        guard buffer.distance(from: split.upperBound, to: buffer.endIndex) >= length else { return nil }
        var r = HTTPRequest(method: String(first[0]), path: url.path, query: [:], headers: headers)
        for q in url.queryItems ?? [] { r.query[q.name] = q.value ?? "" }
        let end = buffer.index(split.upperBound, offsetBy: length)
        r.body = Data(buffer[split.upperBound..<end])
        buffer = Data(buffer[end...])
        return r
    }
}

public struct HTTPResponse: Sendable {
    public var status = 200
    public var type = "text/html; charset=utf-8"
    public var headers: [(String, String)] = []
    public var body = Data()

    public static func json<T: Encodable>(_ value: T, status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, type: "application/json", body: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8))
    }
    public static func text(_ s: String, status: Int) -> HTTPResponse { HTTPResponse(status: status, type: "text/plain; charset=utf-8", body: Data(s.utf8)) }

    private static let names = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large", 429: "Too Many Requests"]

    /// - Parameter isStream: the body follows in chunks, because its length isn't known.
    func head(isStream: Bool = false) -> Data {
        var h = "HTTP/1.1 \(status) \(Self.names[status] ?? "Error")\r\nContent-Type: \(type)\r\n"
        h += isStream ? "Transfer-Encoding: chunked\r\n" : "Content-Length: \(body.count)\r\n"
        // Nothing here may be framed, cached, or allowed to load anything from elsewhere.
        h += "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\n"
        h += "Content-Security-Policy: default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; form-action 'none'; base-uri 'none'\r\n"
        for (k, v) in headers { h += "\(k): \(v)\r\n" }
        return Data((h + "\r\n").utf8)
    }
}

/// One TCP connection. The app wraps Network.framework in this, the tests a plain socket.
public protocol ByteStream: Sendable {
    /// Nil once the other side has closed.
    func read() async throws -> Data?
    /// Returns when the bytes have been handed over, so a slow network slows down the reading of files too.
    func write(_ data: Data) async throws
}
