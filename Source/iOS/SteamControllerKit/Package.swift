// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SteamControllerKit",
    platforms: [
        .iOS(.v17),
        .tvOS(.v17),
        .macOS(.v12),
    ],
    products: [
        .library(name: "SteamControllerKit", targets: ["SteamControllerKit"]),
    ],
    targets: [
        .target(name: "SteamControllerKit"),
        .testTarget(name: "SteamControllerKitTests", dependencies: ["SteamControllerKit"]),
    ]
)
