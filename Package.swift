// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "Silicord",
    platforms: [.macOS("26.6")],
    products: [
        .executable(name: "silicord-ping-bot", targets: ["SilicordPingBot"]),
        .executable(name: "silicord-slash-bot", targets: ["SilicordSlashBot"]),
        .library(name: "Silicord", targets: ["Silicord"]),
        .executable(name: "silicord-rest-smoke", targets: ["SilicordRESTSmoke"]),
        .executable(name: "silicord-gateway-smoke", targets: ["SilicordGatewaySmoke"]),
    ],
    targets: [
        .target(name: "Silicord"),
        .target(name: "SilicordSmokeSupport", dependencies: ["Silicord"]),
        .executableTarget(name: "SilicordRESTSmoke", dependencies: ["Silicord", "SilicordSmokeSupport"]),
        .executableTarget(name: "SilicordGatewaySmoke", dependencies: ["Silicord", "SilicordSmokeSupport"]),
        .executableTarget(name: "SilicordPingBot", dependencies: ["Silicord", "SilicordSmokeSupport"]),
        .executableTarget(name: "SilicordSlashBot", dependencies: ["Silicord", "SilicordSmokeSupport"]),
        .testTarget(name: "SilicordTests", dependencies: ["Silicord"]),
    ],
    swiftLanguageModes: [.v6]
)
