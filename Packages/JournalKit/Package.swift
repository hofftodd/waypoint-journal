// swift-tools-version: 6.4
import PackageDescription

// JournalCore is Foundation-only and also builds on Linux (the ai-delegate job image).
// The SwiftData and Apple-framework targets exist only on Apple platforms.
#if os(Linux)
let appleProducts: [Product] = []
let appleTargets: [Target] = []
#else
let appleProducts: [Product] = [
    .library(name: "JournalStore", targets: ["JournalStore"]),
    .library(name: "JournalPlatform", targets: ["JournalPlatform"]),
]
let appleTargets: [Target] = [
    .target(name: "JournalStore", dependencies: ["JournalCore"]),
    .target(name: "JournalPlatform", dependencies: ["JournalCore", "JournalStore"]),
    .testTarget(name: "JournalStoreTests", dependencies: ["JournalStore", "JournalCore"]),
    // Research and writing on recorded pages with a scripted model: no network, no live model.
    .testTarget(name: "JournalPlatformTests", dependencies: ["JournalPlatform", "JournalStore", "JournalCore"],
                resources: [.copy("Fixtures")]),
    // Compares models on the app's own AI steps (docs/models.md). Mac only: `swift run journal-eval`.
    .executableTarget(name: "journal-eval", dependencies: ["JournalCore", "JournalStore", "JournalPlatform"],
                      path: "Sources/JournalEval"),
]
#endif

let package = Package(
    name: "JournalKit",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [.library(name: "JournalCore", targets: ["JournalCore"])] + appleProducts,
    targets: [
        .target(name: "JournalCore"),
        .testTarget(
            name: "JournalCoreTests",
            dependencies: ["JournalCore"],
            resources: [.copy("Fixtures")]
        ),
    ] + appleTargets
)
