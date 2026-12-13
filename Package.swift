// swift-tools-version: 6.0
// Croisquessein: one package holds the engine, the views, the test doubles and the dev tool.
// The app in App/Croisquessein.xcodeproj refers to this package at `..` and only composes it,
// so a new source file goes here and never touches the project file.
import PackageDescription

let package = Package(
    name: "Croisquessein",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "CroisquesseinRemoteUI", targets: ["CroisquesseinRemoteUI"]),
        .library(name: "CroisquesseinKit", targets: ["CroisquesseinKit"]),
        .library(name: "CroisquesseinUI", targets: ["CroisquesseinUI"]),
        .executable(name: "croisquessein-dev", targets: ["croisquessein-dev"]),
    ],
    targets: [
        // The engine. Never imports SwiftUI.
        .target(name: "CroisquesseinRemote"),
        .target(name: "CroisquesseinKit", dependencies: ["CroisquesseinRemote"]),
        .target(
            name: "CroisquesseinRemoteUI", dependencies: ["CroisquesseinRemote"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "CroisquesseinRemoteUITests", dependencies: ["CroisquesseinRemoteUI", "CroisquesseinRemote"]),
        // The views, and their string tables in Resources/<Area>.xcstrings.
        .target(
            name: "CroisquesseinUI",
            dependencies: ["CroisquesseinKit", "CroisquesseinRemote", "CroisquesseinRemoteUI"],
            resources: [.process("Resources")]
        ),
        // Test doubles and fixture helpers. Not a product: tests only.
        .target(name: "CroisquesseinTestSupport", dependencies: ["CroisquesseinKit"]),
        .executableTarget(name: "croisquessein-dev", dependencies: ["CroisquesseinKit", "CroisquesseinUI"]),
        .testTarget(
            name: "CroisquesseinKitTests",
            dependencies: ["CroisquesseinKit", "CroisquesseinRemote", "CroisquesseinTestSupport", "croisquessein-dev"]
        ),
        .testTarget(
            name: "CroisquesseinUITests",
            dependencies: ["CroisquesseinUI", "CroisquesseinRemote", "CroisquesseinKit", "CroisquesseinTestSupport"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
