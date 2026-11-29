// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "gemini-whip",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(
            name: "gemini-whip",
            targets: ["GeminiWhipCLI"]
        ),
        .library(
            name: "GeminiWhipCore",
            targets: ["GeminiWhipCore"]
        ),
    ],
    targets: [
        .target(
            name: "GeminiWhipCore",
            path: "Sources/GeminiWhipCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        .executableTarget(
            name: "GeminiWhipCLI",
            dependencies: ["GeminiWhipCore"],
            path: "Sources/GeminiWhipCLI"
        ),
        .testTarget(
            name: "GeminiWhipCoreTests",
            dependencies: ["GeminiWhipCore"],
            path: "Tests/GeminiWhipCoreTests"
        ),
    ]
)
