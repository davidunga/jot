// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Edt",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "JotKit",
            path: "Sources/JotKit"
        ),
        .executableTarget(
            name: "Edt",
            dependencies: ["JotKit"],
            path: "Sources/Edt"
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
