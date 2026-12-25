// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "swift-container-engines",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ContainerEngines", targets: ["ContainerEngines"]),
    ],
    targets: [
        // Foundation only: also used by command-line tools on Linux.
        .target(name: "ContainerEngines"),
        .testTarget(
            name: "ContainerEnginesTests",
            dependencies: ["ContainerEngines"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
