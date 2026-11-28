// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokenPulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TokenPulseCore",
            targets: ["TokenPulseCore"]
        ),
        .executable(
            name: "TokenPulse",
            targets: ["TokenPulseApp"]
        ),
        .executable(
            name: "tokenpulse-cli",
            targets: ["TokenPulseCLI"]
        )
    ],
    targets: [
        .target(
            name: "TokenPulseCore",
            path: "Sources/TokenPulseCore"
        ),
        .executableTarget(
            name: "TokenPulseApp",
            dependencies: ["TokenPulseCore"],
            path: "Sources/TokenPulseApp",
            resources: [
                .copy("Resources")
            ]
        ),
        .executableTarget(
            name: "TokenPulseCLI",
            dependencies: ["TokenPulseCore"],
            path: "Sources/TokenPulseCLI"
        ),
        .testTarget(
            name: "TokenPulseCoreTests",
            dependencies: ["TokenPulseCore"],
            path: "Tests/TokenPulseCoreTests"
        )
    ]
)
