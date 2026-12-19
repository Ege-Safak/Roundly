// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Roundly",
    platforms: [.macOS(.v13)],
    products: [.library(name: "RoundlyCore", targets: ["RoundlyCore"])],
    targets: [
        .target(name: "RoundlyCore"),
        .executableTarget(name: "roundly-tool", dependencies: ["RoundlyCore"]),
        .testTarget(
            name: "RoundlyCoreTests",
            dependencies: ["RoundlyCore"],
            resources: [.copy("Fixtures")]
        )
    ]
)
