import Foundation
import PhotoWiseCore

/// The app's dependencies, built once and passed in, so tests can swap any of them.
struct AppEnvironment: Sendable {
    let index: PhotoIndex
    let library: AssetLibrary
    let engine: ScanEngine
    /// Set when the saved index could not be opened and had to be started again.
    let indexWasReset: Bool
    /// True when the saved index is locked for now and an empty one in memory stands in for it.
    var isTemporary = false

    init(index: PhotoIndex, library: AssetLibrary, analyzer: AssetAnalyzer, indexWasReset: Bool = false) {
        self.index = index
        self.library = library
        self.engine = ScanEngine(library: library, analyzer: analyzer, index: index)
        self.indexWasReset = indexWasReset
    }

    static func live() -> AppEnvironment {
        let (index, reset, temporary) = openIndex()
        var environment = AppEnvironment(index: index, library: PhotoKitLibrary(), analyzer: PhotoKitAnalyzer(), indexWasReset: reset)
        environment.isTemporary = temporary
        return environment
    }

    static var indexFolder: URL { URL.applicationSupportDirectory.appending(path: "PhotoWise", directoryHint: .isDirectory) }

    private static func openIndex() -> (PhotoIndex, reset: Bool, temporary: Bool) {
        var folder = indexFolder
        let path = folder.appending(path: "index.sqlite").path(percentEncoded: false)
        // Readable only after the first unlock, and left out of backups because it can always be rebuilt.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        do { return (try PhotoIndex(path: path), false, false) } catch {
            Log.app.error("Index could not be opened: \(String(describing: error), privacy: .public)")
            // Only a damaged file is thrown away. Right after a restart the file is still locked by iOS, and deleting it
            // then would lose the user's marks and corrections. This launch works from memory instead.
            guard (error as? DatabaseError)?.isCorruption == true else { return (try! PhotoIndex.inMemory(), false, true) }
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
            if let fresh = try? PhotoIndex(path: path) { return (fresh, true, false) }
            // Storage is unusable, so work from memory for this launch.
            return (try! PhotoIndex.inMemory(), true, true)
        }
    }
}
