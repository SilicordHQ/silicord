// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "Silicord",
    platforms: [.macOS("26.6")],
    products: [
        .library(name: "Silicord", targets: ["Silicord"]),
        .executable(name: "silicord-rest-smoke", targets: ["SilicordRESTSmoke"]),
    ],
    targets: [
        .target(name: "Silicord"),
        .executableTarget(name: "SilicordRESTSmoke", dependencies: ["Silicord"]),
        .testTarget(name: "SilicordTests", dependencies: ["Silicord"]),
    ],
    swiftLanguageModes: [.v6]
)
