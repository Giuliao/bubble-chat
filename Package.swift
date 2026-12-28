// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BubbleChat",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "BubbleChat", targets: ["BubbleChat"]),
        // The separate Xcode UI-test host links the same feature modules.
        .library(name: "ChatCore", targets: ["ChatCore"]),
        .library(name: "AppUpdateFeature", targets: ["AppUpdateFeature"]),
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
        // Official Sparkle SwiftPM distribution (includes the matching appcast tools).
        .binaryTarget(name: "Sparkle", url: "https://github.com/sparkle-project/Sparkle/releases/download/2.9.6/Sparkle-for-Swift-Package-Manager.zip",
                      checksum: "8d5fb41d960b43f4a68aa14126bf62b098544ec8d191cdcc73eb14e63a8e7606"),
        .target(name: "AppUpdateFeature", dependencies: ["Sparkle"]),
        .testTarget(name: "AppUpdateFeatureTests", dependencies: ["AppUpdateFeature"]),
        .executableTarget(name: "BubbleChat", dependencies: ["ChatCore", "BubbleDesktop", "RSSFeature", "VoiceFeature", "CompanionFeature", "MonitoringFeature", "AppUpdateFeature"],
                          resources: [.process("Resources")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "RSSFeatureTests", dependencies: ["RSSFeature"]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore", "BubbleDesktop", "VoiceFeature", "CompanionFeature", "MonitoringFeature"]),
        .testTarget(name: "MonitorIntegrationTests", dependencies: ["BubbleChat", "MonitoringFeature", "ChatCore", "RSSFeature"])
    ]
)
