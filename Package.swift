// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BubbleChat",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "BubbleChat", targets: ["BubbleChat"]),
        // The separate Xcode UI-test host links the same feature modules.
        .library(name: "ChatCore", targets: ["ChatCore"]),
        .library(name: "BubbleDesktop", targets: ["BubbleDesktop"]),
        .library(name: "RSSFeature", targets: ["RSSFeature"]),
        .library(name: "VoiceFeature", targets: ["VoiceFeature"]),
        .library(name: "CompanionFeature", targets: ["CompanionFeature"]),
        .library(name: "MonitoringFeature", targets: ["MonitoringFeature"])
    ],
    targets: [
        .target(name: "ChatCore", resources: [.copy("Resources/bubble-session.ts"), .copy("Resources/bubble-dsh.mjs")]),
        .target(name: "BubbleDesktop", dependencies: ["ChatCore"]),
        .target(name: "RSSFeature", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "VoiceFeature"),
        .target(name: "CompanionFeature"),
        .target(name: "MonitoringFeature"),
        .executableTarget(name: "BubbleChat", dependencies: ["ChatCore", "BubbleDesktop", "RSSFeature", "VoiceFeature", "CompanionFeature", "MonitoringFeature"],
                          resources: [.process("Resources")]),
        .testTarget(name: "RSSFeatureTests", dependencies: ["RSSFeature"]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore", "BubbleDesktop", "VoiceFeature", "CompanionFeature", "MonitoringFeature"]),
        .testTarget(name: "MonitorIntegrationTests", dependencies: ["BubbleChat", "MonitoringFeature", "ChatCore", "RSSFeature"])
    ]
)
