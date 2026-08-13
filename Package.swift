// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Jot",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "JotKit",
            path: "Sources/JotKit"
        ),
        .executableTarget(
            name: "Jot",
            dependencies: ["JotKit"],
            path: "Sources/Jot"
        ),
        // Headless renderer used to eyeball the UI without a display session.
        .executableTarget(
            name: "JotShot",
            dependencies: ["JotKit"],
            path: "Sources/JotShot"
        )
    ],
    swiftLanguageModes: [.v5]
)
