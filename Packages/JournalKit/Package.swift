// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "JournalKit",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "JournalCore", targets: ["JournalCore"]),
        .library(name: "JournalStore", targets: ["JournalStore"]),
        .library(name: "JournalPlatform", targets: ["JournalPlatform"]),
    ],
    targets: [
        .target(name: "JournalCore"),
        .target(name: "JournalStore", dependencies: ["JournalCore"]),
        .target(name: "JournalPlatform", dependencies: ["JournalCore", "JournalStore"]),
        .testTarget(
            name: "JournalCoreTests",
            dependencies: ["JournalCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
