#if canImport(CryptoKit)
import CryptoKit
import Foundation

/// Talks to PhotoWise Backup. Each message is sealed with AES-256-GCM under the key from the QR code, so nobody else on the
/// Wi-Fi can read a video, pretend to be the computer, or make this phone believe that something was saved.
public struct SealedLink: ComputerLink {
    public enum Failure: Error { case refused(Int), forged }
    let base: URL
    let key: SymmetricKey
    let session: URLSession
    let timeout: TimeInterval

    public init?(computer: PairedComputer, address: String, session: URLSession, timeout: TimeInterval = 60) {
        guard let base = URL(string: "http://\(address):\(computer.port)/v1/\(computer.id)/") else { return nil }
        self.base = base; self.key = SymmetricKey(data: computer.key); self.session = session; self.timeout = timeout
    }

    public func ask(_ operation: String, _ query: [(String, String)], _ body: Data) async throws -> Data {
        let purpose = ([operation] + query.map(\.1)).joined(separator: " ")
        guard let box = try AES.GCM.seal(body, using: key, authenticating: Data("photowise1 request \(purpose)".utf8)).combined else { throw Failure.forged }
        var url = base.appending(path: operation)
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.0, value: $0.1) }) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (answer, response) = try await session.upload(for: request, from: box)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.refused(status) }
        // Tied to this very question, so an old answer can't be played back.
        let nonce = box.prefix(12).map { String(format: "%02x", $0) }.joined()
        return try AES.GCM.open(try AES.GCM.SealedBox(combined: answer), using: key, authenticating: Data("photowise1 reply \(purpose) \(nonce)".utf8))
    }

    /// Asks all likely addresses at once and takes the first that proves it has the key.
    public static func find(_ computer: PairedComputer, addresses: [String], session: URLSession, timeout: TimeInterval, atOnce: Int = 48) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            var rest = addresses.makeIterator()
            func next() {
                guard let a = rest.next() else { return }
                group.addTask {
                    guard let link = SealedLink(computer: computer, address: a, session: session, timeout: timeout) else { return nil }
                    // "check" with nothing to check: it proves the key and changes nothing.
                    return (try? await link.ask("check", [], Data(#"{"ids":[]}"#.utf8))) == nil ? nil : a
                }
            }
            for _ in 0..<atOnce { next() }
            while let r = await group.next() {
                if let r { group.cancelAll(); return r }
                next()
            }
            return nil
        }
    }
}
#endif
