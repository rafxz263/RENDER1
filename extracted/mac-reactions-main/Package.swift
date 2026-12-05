// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacReactions",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacReactions", targets: ["MacReactions"])
    ],
    targets: [
        .target(
            name: "MacReactions"
        ),
        .executableTarget(
            name: "ReactionsDemo",
            dependencies: ["MacReactions"]
        ),
        .testTarget(
            name: "MacReactionsTests",
            dependencies: ["MacReactions"]
        )
    ]
)
