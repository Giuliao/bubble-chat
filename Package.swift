// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BubleChat",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "BubleChat", targets: ["BubleChat"])],
    targets: [
        .target(name: "ChatCore", resources: [.copy("Resources/buble-session.ts")]),
        .target(name: "BubbleDesktop", dependencies: ["ChatCore"]),
        .executableTarget(name: "BubleChat", dependencies: ["ChatCore", "BubbleDesktop"]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore", "BubbleDesktop"])
    ]
)
