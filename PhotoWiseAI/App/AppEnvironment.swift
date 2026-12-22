import Foundation
import PhotoWiseCore

/// The app's dependencies, built once and passed in, so tests can swap any of them.
struct AppEnvironment: Sendable {
    let index: PhotoIndex
    let library: AssetLibrary
    let engine: ScanEngine
    /// Set when the saved index could not be opened and had to be started again.
    let indexWasReset: Bool

    init(index: PhotoIndex, library: AssetLibrary, analyzer: AssetAnalyzer, indexWasReset: Bool = false) {
        self.index = index
        self.library = library
        self.engine = ScanEngine(library: library, analyzer: analyzer, index: index)
        self.indexWasReset = indexWasReset
    }

    static func live() -> AppEnvironment {
        let (index, reset) = openIndex()
        return AppEnvironment(index: index, library: PhotoKitLibrary(), analyzer: PhotoKitAnalyzer(), indexWasReset: reset)
    }

    static var indexFolder: URL { URL.applicationSupportDirectory.appending(path: "PhotoWise", directoryHint: .isDirectory) }

    private static func openIndex() -> (PhotoIndex, Bool) {
        var folder = indexFolder
        let path = folder.appending(path: "index.sqlite").path(percentEncoded: false)
        // Readable only after the first unlock, and left out of backups because it can always be rebuilt.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        do { return (try PhotoIndex(path: path), false) } catch {
            Log.app.error("Index could not be opened, rebuilding: \(String(describing: error), privacy: .public)")
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
            if let fresh = try? PhotoIndex(path: path) { return (fresh, true) }
            // Storage is unusable, so work from memory for this launch.
            return (try! PhotoIndex.inMemory(), true)
        }
    }
}
