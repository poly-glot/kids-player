// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PlayerServer",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.115.0"),
    ],
    targets: [
        .target(name: "App", dependencies: [.product(name: "Vapor", package: "vapor")]),
        .executableTarget(name: "PlayerServer", dependencies: ["App"], path: "Sources/Run"),
        .testTarget(
            name: "AppTests",
            dependencies: ["App", .product(name: "VaporTesting", package: "vapor")]
        ),
    ]
)
