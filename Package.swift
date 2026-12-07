// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FB2ToEPUB",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FB2Core", targets: ["FB2Core"]),
        .executable(name: "fb2epub", targets: ["fb2epub"]),
        .executable(name: "FB2ToEPUB", targets: ["FB2ToEPUB"]),
    ],
    targets: [
        // Conversion engine: Foundation, Compression, CryptoKit, NaturalLanguage only.
        .target(name: "FB2Core"),
        // Command-line wrapper, used for tests and scripting.
        .executableTarget(name: "fb2epub", dependencies: ["FB2Core"]),
        // The drag-and-drop app (bundled into a .app by the Makefile).
        .executableTarget(name: "FB2ToEPUB", dependencies: ["FB2Core"]),
        .testTarget(name: "FB2CoreTests", dependencies: ["FB2Core"]),
    ]
)
