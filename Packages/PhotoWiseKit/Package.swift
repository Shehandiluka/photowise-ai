// swift-tools-version:5.9
import PackageDescription

// PhotoWiseCore is pure Swift (no Apple UI/photo frameworks), so its tests run anywhere Swift runs.
// PhotoWiseMedia wraps Vision/CoreGraphics and is compiled only on Apple platforms.
var targets: [Target] = []
#if os(Linux)
targets += [
    .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),
    .target(name: "PhotoWiseCore", dependencies: ["CSQLite"]),
]
#else
targets += [
    .target(name: "PhotoWiseCore", linkerSettings: [.linkedLibrary("sqlite3")]),
]
#endif
targets += [
    .target(name: "PhotoWiseMedia", dependencies: ["PhotoWiseCore"]),
    .testTarget(name: "PhotoWiseCoreTests", dependencies: ["PhotoWiseCore"]),
    .testTarget(name: "PhotoWiseMediaTests", dependencies: ["PhotoWiseMedia", "PhotoWiseCore"]),
]

let package = Package(
    name: "PhotoWiseKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PhotoWiseCore", targets: ["PhotoWiseCore"]),
        .library(name: "PhotoWiseMedia", targets: ["PhotoWiseMedia"]),
    ],
    targets: targets
)
