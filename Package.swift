// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BubleChat",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "BubleChat", targets: ["BubleChat"])],
    targets: [
        .target(name: "ChatCore"),
        .executableTarget(name: "BubleChat", dependencies: ["ChatCore"]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore"])
    ]
)
