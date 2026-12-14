// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BubleChat",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "BubleChat", targets: ["BubleChat"])],
    targets: [
        .target(name: "ChatCore", resources: [.copy("Resources/buble-session.ts"), .copy("Resources/buble-dsh.mjs")]),
        .target(name: "BubbleDesktop", dependencies: ["ChatCore"]),
        .target(name: "RSSFeature", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "VoiceFeature"),
        .target(name: "CompanionFeature"),
        .target(name: "MonitoringFeature"),
        .executableTarget(name: "BubleChat", dependencies: ["ChatCore", "BubbleDesktop", "RSSFeature", "VoiceFeature", "CompanionFeature", "MonitoringFeature"]),
        .testTarget(name: "RSSFeatureTests", dependencies: ["RSSFeature"]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore", "BubbleDesktop", "VoiceFeature", "CompanionFeature", "MonitoringFeature"])
    ]
)
