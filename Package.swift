// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RealtimeHUD",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "RealtimeHUD",
            path: "Sources/RealtimeHUD",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(
            name: "RealtimeHUDTests",
            dependencies: ["RealtimeHUD"],
            path: "Tests/RealtimeHUDTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
