import Foundation

/// How good a picture has to be for where it is shown.
public enum ImageLevel: Int, Sendable, CaseIterable {
    /// Small cells that scroll quickly.
    case grid
    /// Side-by-side review, sharp at the size it is drawn.
    case review
    /// One picture filling the screen, with room to zoom.
    case full
}

public struct PixelSize: Sendable, Hashable {
    public var width: Int
    public var height: Int
    public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }
    public var longEdge: Int { max(width, height) }
}

/// Identifies one rendering of one version of one asset. Two requests share a picture only if all of this matches,
/// so a grid thumbnail can never stand in for a full-screen image.
public struct ImageRequest: Sendable, Hashable {
    public var assetID: String
    /// Changes when the photo is edited, which retires everything cached for the old version.
    public var version: Double
    public var level: ImageLevel
    public var target: PixelSize
    public var fills: Bool

    public init(assetID: String, version: Double, level: ImageLevel, target: PixelSize, fills: Bool) {
        self.assetID = assetID
        self.version = version
        self.level = level
        self.target = target
        self.fills = fills
    }

    public init(asset: PhotoAssetRecord, level: ImageLevel, viewWidth: Double, viewHeight: Double, scale: Double, fills: Bool) {
        self.init(assetID: asset.id, version: asset.modificationDate?.timeIntervalSince1970 ?? 0, level: level,
                  target: Self.target(asset: PixelSize(asset.pixelWidth, asset.pixelHeight), level: level, viewWidth: viewWidth, viewHeight: viewHeight, scale: scale, fills: fills), fills: fills)
    }

    /// Extra pixels for zooming, and a ceiling so that no decoded picture exceeds about 64 MB.
    static func zoomRoom(_ level: ImageLevel) -> Double { level == .full ? 3 : 1 }
    public static let longEdgeLimit = 4096

    /// The size to ask for: enough for every screen pixel, in the asset's own shape, never more than the asset has.
    public static func target(asset: PixelSize, level: ImageLevel, viewWidth: Double, viewHeight: Double, scale: Double, fills: Bool) -> PixelSize {
        guard asset.width > 0, asset.height > 0, viewWidth > 0, viewHeight > 0 else { return PixelSize(256, 256) }
        let room = scale * zoomRoom(level)
        let x = viewWidth * room / Double(asset.width), y = viewHeight * room / Double(asset.height)
        var k = fills ? max(x, y) : min(x, y)
        k = min(k, Double(longEdgeLimit) / Double(asset.longEdge))
        // Rounding up to steps lets slightly different cell sizes share one cached picture.
        let step = level == .grid ? 64.0 : 256.0
        let long = (Double(asset.longEdge) * k / step).rounded(.up) * step
        k = min(1, long / Double(asset.longEdge), Double(longEdgeLimit) / Double(asset.longEdge))
        return PixelSize(max(1, Int((Double(asset.width) * k).rounded())), max(1, Int((Double(asset.height) * k).rounded())))
    }
}

public enum ImageProblem: Sendable, Equatable {
    /// The original is in iCloud, and downloads are not allowed right now.
    case needsDownload
    case offline
    /// The asset is gone, or access to it was withdrawn.
    case missing
    case failed
}

public enum ImageEvent<Image: Sendable>: Sendable {
    /// Something to look at while waiting. Never the final word: the view must show it as a preview.
    case preview(Image)
    case progress(Double)
    /// As sharp as was asked for.
    case final(Image)
    /// Nothing sharper is coming. An earlier `preview` may still be on screen.
    case problem(ImageProblem)
}

/// One answer from the photo library, before anyone has judged it.
public struct ImageDelivery<Image: Sendable>: Sendable {
    public var image: Image?
    public var size: PixelSize
    public var isDegraded: Bool
    public var isInCloud: Bool
    public var problem: ImageProblem?
    public init(image: Image?, size: PixelSize, isDegraded: Bool, isInCloud: Bool = false, problem: ImageProblem? = nil) {
        self.image = image
        self.size = size
        self.isDegraded = isDegraded
        self.isInCloud = isInCloud
        self.problem = problem
    }
}

public protocol ImageFetcher<Image>: Sendable {
    associatedtype Image: Sendable
    /// Starts loading and returns a function that cancels it. May deliver degraded pictures before the last one.
    func fetch(_ request: ImageRequest, allowNetwork: Bool, progress: @escaping @Sendable (Double) -> Void,
               deliver: @escaping @Sendable (ImageDelivery<Image>) -> Void) -> @Sendable () -> Void
}

/// Loads, shares and caches pictures at several resolutions.
/// - Only pictures that reached the requested size are cached.
/// - Views asking for the same thing share one library request, which is cancelled when the last of them leaves.
public final class ImagePipeline<Image: Sendable>: @unchecked Sendable {
    private struct FlightKey: Hashable { let request: ImageRequest, allowNetwork: Bool }
    private final class Flight {
        var listeners: [UUID: AsyncStream<ImageEvent<Image>>.Continuation] = [:]
        var preview: Image?
        var cancel: (@Sendable () -> Void)?
        var isOver = false
    }
    private struct Entry { var image: Image; var cost: Int; var used: UInt64 }

    private let fetcher: any ImageFetcher<Image>
    private let lock = NSLock()
    private var cache: [ImageRequest: Entry] = [:]
    private var flights: [FlightKey: Flight] = [:]
    private var clock: UInt64 = 0
    private var totalCost = 0
    public let costLimit: Int

    public init(fetcher: any ImageFetcher<Image>, costLimit: Int = 160 << 20) {
        self.fetcher = fetcher
        self.costLimit = costLimit
    }

    public func events(for request: ImageRequest, allowNetwork: Bool) -> AsyncStream<ImageEvent<Image>> {
        AsyncStream { continuation in
            if let hit = cached(request) {
                continuation.yield(.final(hit))
                continuation.finish()
                return
            }
            if let smaller = bestSmaller(than: request) { continuation.yield(.preview(smaller)) }
            let key = FlightKey(request: request, allowNetwork: allowNetwork), id = UUID()
            continuation.onTermination = { [weak self] _ in self?.leave(key, id) }
            join(key, id, continuation)
        }
    }

    // MARK: Requests

    private func join(_ key: FlightKey, _ id: UUID, _ continuation: AsyncStream<ImageEvent<Image>>.Continuation) {
        let (flight, isNew) = lock.withLock { () -> (Flight, Bool) in
            if let f = flights[key] {
                f.listeners[id] = continuation
                if let p = f.preview { continuation.yield(.preview(p)) }
                return (f, false)
            }
            let f = Flight()
            f.listeners[id] = continuation
            flights[key] = f
            return (f, true)
        }
        guard isNew else { return }
        // Holding the flight itself, not the key, keeps a late answer from reaching a newer request.
        let cancel = fetcher.fetch(key.request, allowNetwork: key.allowNetwork) { [weak self] p in
            self?.send(.progress(p), to: flight)
        } deliver: { [weak self] in
            self?.receive($0, key, flight)
        }
        let abandoned = lock.withLock { () -> Bool in
            flight.cancel = cancel
            return flight.isOver && flight.listeners.isEmpty
        }
        if abandoned { cancel() }
    }

    private func leave(_ key: FlightKey, _ id: UUID) {
        let cancel = lock.withLock { () -> (@Sendable () -> Void)? in
            guard let f = flights[key], f.listeners.removeValue(forKey: id) != nil, f.listeners.isEmpty else { return nil }
            f.isOver = true
            flights[key] = nil
            return f.cancel
        }
        cancel?()
    }

    private func send(_ event: ImageEvent<Image>, to flight: Flight) {
        let listeners = lock.withLock { flight.isOver ? [] : Array(flight.listeners.values) }
        listeners.forEach { $0.yield(event) }
    }

    private func receive(_ d: ImageDelivery<Image>, _ key: FlightKey, _ flight: Flight) {
        if d.isDegraded {
            guard let image = d.image else { return }
            lock.withLock { flight.preview = image }
            send(.preview(image), to: flight)
            return
        }
        var events: [ImageEvent<Image>] = []
        if let image = d.image, Self.isSharpEnough(d.size, for: key.request) {
            events = [.final(image)]
        } else {
            // The library sometimes ends with a tiny local copy, or with nothing. Neither is what was asked for.
            if let image = d.image { events.append(.preview(image)) }
            events.append(.problem(d.problem ?? (d.isInCloud || d.image != nil ? .needsDownload : .failed)))
        }
        let listeners = lock.withLock { () -> [AsyncStream<ImageEvent<Image>>.Continuation] in
            guard !flight.isOver else { return [] }
            flight.isOver = true
            if flights[key] === flight { flights[key] = nil }
            if case .final(let image)? = events.first { store(image, d.size, key.request) }
            defer { flight.listeners = [:] }
            return Array(flight.listeners.values)
        }
        for l in listeners {
            events.forEach { l.yield($0) }
            l.finish()
        }
    }

    /// Photos may round, so a little under the target passes. A thumbnail does not.
    public static func isSharpEnough(_ size: PixelSize, for request: ImageRequest) -> Bool {
        Double(size.longEdge) >= Double(request.target.longEdge) * 0.85
    }

    // MARK: Cache

    private func cached(_ r: ImageRequest) -> Image? {
        lock.withLock {
            clock += 1
            cache[r]?.used = clock
            return cache[r]?.image
        }
    }

    /// The sharpest cached picture of the same version of the same asset. Shown only as a preview.
    private func bestSmaller(than r: ImageRequest) -> Image? {
        lock.withLock {
            cache.filter { $0.key.assetID == r.assetID && $0.key.version == r.version }.max { $0.key.target.longEdge < $1.key.target.longEdge }?.value.image
        }
    }

    /// Call with the lock held.
    private func store(_ image: Image, _ size: PixelSize, _ r: ImageRequest) {
        let cost = size.width * size.height * 4
        guard cost <= costLimit / 2 else { return }
        // A new version of an asset pushes out every older one.
        for k in cache.keys where k.assetID == r.assetID && k.version != r.version { drop(k) }
        drop(r)
        clock += 1
        cache[r] = Entry(image: image, cost: cost, used: clock)
        totalCost += cost
        if totalCost > costLimit { trim(to: costLimit * 3 / 4) }
    }

    private func drop(_ r: ImageRequest) { if let e = cache.removeValue(forKey: r) { totalCost -= e.cost } }

    private func trim(to limit: Int) {
        for (k, _) in cache.sorted(by: { $0.value.used < $1.value.used }) {
            if totalCost <= limit { break }
            drop(k)
        }
    }

    public func forget(_ ids: Set<String>) { lock.withLock { for k in cache.keys where ids.contains(k.assetID) { drop(k) } } }
    /// For memory warnings. Pictures on screen are held by their views and stay.
    public func removeAll() { lock.withLock { cache = [:]; totalCost = 0 } }
    public var usage: (count: Int, bytes: Int, inFlight: Int) { lock.withLock { (cache.count, totalCost, flights.count) } }
}
